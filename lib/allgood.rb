# frozen_string_literal: true

require_relative "allgood/version"
require_relative "allgood/engine"
require_relative "allgood/configuration"
require_relative "allgood/cache_store"
require_relative "allgood/rate_window"
require_relative "allgood/host_capacity"

module Allgood
  class Error < StandardError; end
  # Your code goes here...
end
