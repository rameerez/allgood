# frozen_string_literal: true

# Run separately from the adapter-independent suite. Use an empty, local
# PostgreSQL test database only, with distinct primary and cache pools.
require "tmpdir"
require "fileutils"
require "securerandom"

ENV["RAILS_ENV"] = "test"
%w[DATABASE_URL PRIMARY_DATABASE_URL CACHE_DATABASE_URL SOLID_CACHE_CONFIG].each { |key| ENV.delete(key) }
root = Dir.mktmpdir("allgood-postgres")
at_exit { FileUtils.remove_entry_secure(root) }
FileUtils.mkdir_p("#{root}/config")
File.write("#{root}/config/database.yml", <<~YAML)
  test:
    primary: &settings
      adapter: postgresql
      database: allgood_rate_limit_test
      pool: 12
    cache:
      <<: *settings
YAML
File.write("#{root}/config/cache.yml", "test:\n  database: cache\n")

require "rails"
require "active_record/railtie"
require "action_controller/railtie"
require "solid_cache"
require "allgood"
require "active_support/testing/time_helpers"
require "minitest/autorun"

class RateTestApp < Rails::Application
  config.load_defaults 8.1
  config.secret_key_base = SecureRandom.hex(64)
  config.eager_load = false
  config.cache_store = :solid_cache_store
end

RateTestApp.config.root = root
RateTestApp.initialize!

raise "test database required" unless ActiveRecord::Base.connection_db_config.database == "allgood_rate_limit_test"
unless SolidCache::Entry.table_exists?
  load Gem.loaded_specs.fetch("solid_cache").full_gem_path + "/lib/generators/solid_cache/install/templates/db/cache_schema.rb"
  # The initial table check ran on the cache pool. The primary pool just
  # created the index that Solid Cache needs for its first upsert.
  SolidCache::Entry.reset_column_information
end

class SolidCacheRateTest < Minitest::Test
  include ActiveSupport::Testing::TimeHelpers

  def test_concurrent_first_reservations
    assert_instance_of SolidCache::Store, Allgood::CacheStore.instance.rate_store
    refute_same SolidCache::Record.connection_pool, ActiveRecord::Base.connection_pool

    travel_to Time.utc(2024, 6, 1, 15, 30) do
      12.times do |index|
        limit = index.even? ? 1 : 3
        check = { name: SecureRandom.hex(8), rate: { max_runs: limit, period: "hour" } }
        ready, start = Queue.new, Queue.new
        threads = 8.times.map do
          Thread.new do
            Rails.application.executor.wrap do
              ready << true
              start.pop
              Allgood.configuration.should_run_check?(check.dup)
            end
          end
        end
        threads.size.times { ready.pop }
        threads.size.times { start << true }
        assert_equal limit, threads.map(&:value).count(true)
      end
    end
  end
end
