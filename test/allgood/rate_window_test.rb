# frozen_string_literal: true

require_relative "../test_helper"

class RateWindowTest < Minitest::Test
  include Rack::Test::Methods

  def app
    TEST_ROUTER
  end

  def setup
    @original_zone = Time.zone
    Time.zone = "UTC"
    Allgood.instance_variable_set(:@configuration, nil)
    Allgood::CacheStore.instance.send(:initialize)
    header "Accept", "application/json"
  end

  def teardown
    Time.zone = @original_zone
  end

  def test_a_daily_check_uses_one_budget_until_local_midnight
    Rails.stub(:cache, ActiveSupport::Cache::MemoryStore.new) do
      travel_to Time.utc(2024, 4, 5, 1, 15) do
        requests = 0
        Allgood.configuration.check("Inventory API", run: "1 time per day") do
          requests += 1
          make_sure true
        end
        request_check(200, skipped: false)
        travel 3.hours
        request_check(200, skipped: true)
        assert_equal 1, requests
        travel_to Time.utc(2024, 4, 6, 0)
        request_check(200, skipped: false)
        assert_equal 2, requests
      end
    end
  end

  def test_the_first_read_after_a_failure_retries_at_the_boundary
    [ActiveSupport::Cache::MemoryStore.new, ActiveSupport::Cache::NullStore.new].each do |cache|
      Rails.stub(:cache, cache) do
        travel_to Time.utc(2024, 12, 31, 23, 59, 58) do
          requests = 0
          Allgood.configuration.check("Inventory API", run: "3 times per hour") do
            requests += 1
            make_sure requests > 1, "Unavailable"
          end
          request_check(503, skipped: false)
          travel 1.second
          check = request_check(503, skipped: true)
          assert_includes check.fetch("message"), "Unavailable"
          assert_equal 1, requests
          travel 1.second
          request_check(200, skipped: false)
          assert_equal 2, requests
        end
      end
      Allgood.configuration.checks.clear
    end
  end

  def test_null_store_local_cache_does_not_forget_the_budget_between_requests
    cache = ActiveSupport::Cache::NullStore.new
    Rails.stub(:cache, cache) do
      Allgood.configuration.check("Inventory API", run: "1 time per hour") { make_sure true }
      cache.with_local_cache { request_check(200, skipped: false) }
      cache.with_local_cache { request_check(200, skipped: true) }
    end
  end

  def test_the_repeated_hour_is_a_new_hour_but_the_same_local_day
    Time.use_zone("America/New_York") do
      Rails.stub(:cache, ActiveSupport::Cache::MemoryStore.new) do
        travel_to Time.utc(2024, 11, 3, 4, 1) do
          hourly = { name: "Inventory", rate: { max_runs: 1, period: "hour" } }
          daily = { name: "Forecast", rate: { max_runs: 1, period: "day" } }
          assert Allgood.configuration.should_run_check?(daily)
          travel_to Time.utc(2024, 11, 3, 5, 59)
          assert Allgood.configuration.should_run_check?(hourly)
          travel 1.minute
          assert Allgood.configuration.should_run_check?(hourly)
          refute Allgood.configuration.should_run_check?(hourly)
          travel_to Time.utc(2024, 11, 4, 4, 59)
          refute Allgood.configuration.should_run_check?(daily)
          travel 1.minute
          assert Allgood.configuration.should_run_check?(daily)
        end
      end
    end
  end

  def test_a_late_result_does_not_cancel_the_next_windows_retry
    Rails.stub(:cache, ActiveSupport::Cache::MemoryStore.new) do
      travel_to Time.utc(2024, 6, 1, 10, 59, 59) do
        requests = 0
        advance = -> { travel 2.seconds }
        Allgood.configuration.check("Slow API", run: "1 time per hour") do
          requests += 1
          advance.call
          make_sure requests > 1
        end
        request_check(503, skipped: false)
        request_check(200, skipped: false)
        request_check(200, skipped: true)
        assert_equal 2, requests
      end
    end
  end

  def test_ordinary_health_checks_do_not_issue_cache_probes
    cache = ActiveSupport::Cache::MemoryStore.new
    Rails.stub(:cache, cache) do
      Allgood.configuration.check("Local capacity") { make_sure true }
      request_check(200, skipped: false)
      refute cache.exist?("allgood_rails_cache_test_ok")
      refute cache.exist?("allgood:last_result:local-capacity")
    end
  end

  def test_concurrent_requests_share_the_configured_allowance
    Rails.stub(:cache, ActiveSupport::Cache::MemoryStore.new) do
      travel_to Time.utc(2024, 4, 5, 1, 15) do
        config = Allgood.configuration
        config.check("Inventory API", run: "3 times per hour") { make_sure true }
        registered = config.checks.first
        ready, start = Queue.new, Queue.new
        threads = 12.times.map do
          Thread.new do
            ready << true
            start.pop
            config.should_run_check?(registered.dup)
          end
        end
        threads.length.times { ready.pop }
        threads.length.times { start << true }
        assert_equal 3, threads.map(&:value).count(true)
        refute registered.key?(:window)
        refute registered.key?(:skip_reason)
      end
    end
  end

  def test_a_skipped_request_waiting_for_the_first_result_cannot_report_success
    Rails.stub(:cache, ActiveSupport::Cache::MemoryStore.new) do
      config = Allgood.configuration
      config.check("Inventory API", run: "1 time per hour") { flunk }
      first = config.checks.first.dup
      assert config.should_run_check?(first)
      request_check(503, skipped: true)
      first[:window].record(success: true, message: "Ready")
      request_check(200, skipped: true)
      refute config.checks.first.key?(:window)
    end
  end

  def test_a_success_that_finishes_after_a_failure_cannot_mask_the_failure
    Rails.stub(:cache, ActiveSupport::Cache::MemoryStore.new) do
      config = Allgood.configuration
      config.check("Network", run: "3 times per hour") { raise "unexpected call" }
      first, second = 2.times.map { config.checks.first.dup }
      assert config.should_run_check?(first)
      assert config.should_run_check?(second)
      first[:window].record(success: false, message: "Down")
      second[:window].record(success: true, message: "Up")

      check = request_check(503, skipped: true)
      assert_includes check.fetch("message"), "Down"
    end
  end

  def test_check_names_that_parameterize_to_the_same_value_keep_separate_budgets
    Rails.stub(:cache, ActiveSupport::Cache::MemoryStore.new) do
      first = { name: "API: A", rate: { max_runs: 1, period: "hour" } }
      second = first.merge(name: "API A")
      assert_equal first[:name].parameterize, second[:name].parameterize
      [first, second].each do |check|
        assert Allgood.configuration.should_run_check?(check)
        refute Allgood.configuration.should_run_check?(check)
      end
    end
  end

  def test_the_current_legacy_budget_survives_an_upgrade_and_the_old_expiration
    cache = ActiveSupport::Cache::MemoryStore.new
    Rails.stub(:cache, cache) do
      travel_to Time.utc(2024, 4, 5, 1, 15) do
        period = Time.current.strftime("%Y-%m-%d")
        cache.write("allgood:runs_count:api:#{period}", 1, expires_in: 1.hour)
        cache.write("allgood:last_result:api", { success: true, message: "Before", time: Time.current }, expires_in: 1.hour)
        requests = 0
        Allgood.configuration.check("API", run: "2 times per day") do
          requests += 1
          make_sure true, "After"
        end
        request_check(200, skipped: false)
        travel 3.hours
        check = request_check(200, skipped: true)
        assert_equal 1, requests
        assert_includes check.fetch("message"), "After"
      end
    end
  end

  def test_read_write_only_cache_adapters_can_reserve_checks
    [false, true].each do |unsupported|
      data = {}
      cache = Object.new
      cache.define_singleton_method(:read) { |key| data[key] }
      cache.define_singleton_method(:write) { |key, value, **| data[key] = value }
      cache.define_singleton_method(:increment) { |*| raise NotImplementedError } if unsupported
      Rails.stub(:cache, cache) do
        check = { name: "Inventory", rate: { max_runs: 1, period: "hour" } }
        assert Allgood.configuration.should_run_check?(check)
        refute Allgood.configuration.should_run_check?(check)
      end
    end
  end

  def test_an_unavailable_counter_never_runs_the_check_or_reuses_a_green_result
    cache = ActiveSupport::Cache::MemoryStore.new
    Rails.stub(:cache, cache) do
      attempts = 0
      Allgood.configuration.check("Inventory API", run: "2 times per hour") do
        attempts += 1
        make_sure true
      end
      request_check(200, skipped: false)
      cache.stub(:increment, nil) do
        request_check(503, skipped: true)
      end
      assert_equal 1, attempts
    end
  end

  private

  def request_check(status, skipped:)
    get "/"
    assert_equal status, last_response.status
    check = JSON.parse(last_response.body).fetch("checks").first
    assert_equal skipped, !!check["skipped"]
    check
  end
end
