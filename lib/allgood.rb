# frozen_string_literal: true

require_relative "allgood/version"
require_relative "allgood/engine"
require_relative "allgood/configuration"
require_relative "allgood/cache_store"
require_relative "allgood/healthcheck"

module Allgood
  class Error < StandardError; end

  # Runs the configured checks outside a request, from a rake task, a job or
  # a console, with the same caching, rate limits and timeouts as the page.
  def self.run_checks
    Healthcheck.new.run
  end
end
