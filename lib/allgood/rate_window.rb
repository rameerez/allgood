# frozen_string_literal: true

require "digest/sha2"

module Allgood
  # Each request keeps the window it started in, even if a slow check
  # finishes after the next hour or local midnight.
  class RateWindow
    attr_reader :last_result, :skip_reason

    def initialize(check, period, reset_at, now)
      @store = CacheStore.instance.rate_store
      @rate = check.fetch(:rate)
      @reset_at = reset_at
      @ttl = (reset_at - now).ceil
      name = check.fetch(:name)
      @key = "allgood:rate:#{Digest::SHA256.hexdigest(name)}:#{@rate[:period]}:#{reset_at.to_i}"
      # A successful concurrent call cannot overwrite a failure.
      @last_result = @store.read("#{@key}:failure") || @store.read("#{@key}:result")
      carry_over(name.parameterize, period) unless @last_result
      @skip_reason = reserve
    end

    def record(result)
      value = result.merge(time: Time.current, runs: @runs, carried: carried_runs)
      kind = result[:success] ? "result" : "failure"
      @store.write("#{@key}:#{kind}", value, expires_in: @ttl)
    end

    private

    # nil grants one run. A failed result suppresses retries for the rest
    # of this window, even if the configured budget is greater than one.
    def reserve
      maximum = @rate.fetch(:max_runs)
      reset = @reset_at.strftime("%H:%M:%S %Z")
      if @last_result && !@last_result[:success]
        return "Rate limited. Waiting until #{reset} to retry failed check"
      end

      if !@last_result || @last_result[:runs] < maximum
        count = increment("#{@key}:runs")
        unless count
          @last_result = nil
          return "Could not reserve a health check"
        end
        @runs = count + carried_runs
        return if @runs <= maximum
      end

      "Rate limited (#{maximum}/#{maximum} runs this #{@rate[:period]}). Next check at #{reset}"
    end

    def increment(key)
      if defined?(SolidCache::Store) && @store.is_a?(SolidCache::Store)
        # Solid Cache locks an existing counter before incrementing it.
        # On the first request there is no row to lock. An upsert in the
        # same transaction serializes creation across app workers.
        SolidCache::Record.transaction do
          @store.increment(key, 1, expires_in: @ttl) if @store.write("#{@key}:gate", true, expires_in: @ttl)
        end
      elsif @store.respond_to?(:increment)
        @store.increment(key, 1, expires_in: @ttl)
      else
        increment_without_counter(key)
      end
    rescue NotImplementedError
      increment_without_counter(key)
    end

    # Read/write-only adapters can serialize reservations in one process.
    COUNTER_LOCK = Mutex.new

    def increment_without_counter(key)
      COUNTER_LOCK.synchronize do
        count = @store.read(key).to_i + 1
        count if @store.write(key, count, expires_in: @ttl)
      end
    end

    # Carry the current period's already charged calls over from 0.3/0.4.0.
    def carry_over(slug, period)
      runs = @store.read("allgood:runs_count:#{slug}:#{period}").to_i
      return if runs.zero?

      previous = @store.read("allgood:last_result:#{slug}")
      previous ||= { success: false, message: "No completed check", time: Time.current }
      @last_result = previous.merge(runs: runs, carried: runs)
      @store.write("#{@key}:result", @last_result, expires_in: @ttl, unless_exist: true)
    end

    def carried_runs
      @last_result ? @last_result[:carried].to_i : 0
    end
  end
end
