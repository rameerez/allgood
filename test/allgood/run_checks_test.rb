# frozen_string_literal: true

require_relative "../test_helper"

class RunChecksTest < Minitest::Test
  def setup
    Allgood.instance_variable_set(:@configuration, nil)
    @config = Allgood.configuration
    Allgood::CacheStore.instance.send(:initialize)
  end

  def test_runs_checks_without_a_request
    @config.check("Passes") { make_sure true }
    @config.check("Fails") { make_sure false, "broken" }
    @config.check("Skipped", if: false) { make_sure true }

    results = Allgood.run_checks.to_h { |result| [result[:name], result] }

    assert results["Passes"][:success]
    refute results["Fails"][:success]
    assert_equal "broken", results["Fails"][:message]
    assert results["Skipped"][:skipped]
  end

  def test_a_rate_limited_check_reports_its_last_result_between_runs
    @config.check("Daily", run: "1 times per day") { make_sure true, "fine" }

    assert_equal "fine", Allgood.run_checks.first[:message]

    second = Allgood.run_checks.first

    assert second[:skipped]
    assert_includes second[:message], "Last check passed"
  end
end
