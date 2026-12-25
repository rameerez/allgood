module Allgood
  class Configuration
    attr_reader :checks
    attr_accessor :default_timeout

    def initialize
      @checks = []
      @default_timeout = 10 # Default timeout of 10 seconds
    end

    def check(name, **options, &block)
      check_info = {
        name: name,
        block: block,
        timeout: options[:timeout] || @default_timeout,
        options: options,
        status: :pending
      }

      # Handle rate limiting
      if options[:run]
        begin
          check_info[:rate] = parse_run_frequency(options[:run])
        rescue ArgumentError => e
          check_info[:status] = :skipped
          check_info[:skip_reason] = "Invalid run frequency: #{e.message}"
          @checks << check_info
          return
        end
      end

      # Handle environment-specific options
      if options[:only]
        environments = Array(options[:only])
        unless environments.include?(Rails.env.to_sym)
          check_info[:status] = :skipped
          check_info[:skip_reason] = "Only runs in #{environments.join(', ')}"
          @checks << check_info
          return
        end
      end

      if options[:except]
        environments = Array(options[:except])
        if environments.include?(Rails.env.to_sym)
          check_info[:status] = :skipped
          check_info[:skip_reason] = "This check doesn't run in #{environments.join(', ')}"
          @checks << check_info
          return
        end
      end

      # Handle conditional checks
      if options.key?(:if)
        condition = options[:if]
        unless condition.is_a?(Proc) ? condition.call : condition
          check_info[:status] = :skipped
          check_info[:skip_reason] = "Check condition not met"
          @checks << check_info
          return
        end
      end

      if options.key?(:unless)
        condition = options[:unless]
        if condition.is_a?(Proc) ? condition.call : condition
          check_info[:status] = :skipped
          check_info[:skip_reason] = "Check `unless` condition met"
          @checks << check_info
          return
        end
      end

      check_info[:status] = :active
      @checks << check_info
    end

    def run_check(&block)
      CheckRunner.new.instance_eval(&block)
    end

    def should_run_check?(check)
      rate = check[:rate]
      return true unless rate

      now = Time.current
      window = RateWindow.new(check, current_period(rate, now), next_period_start(rate, now), now)
      check[:window] = window
      check[:skip_reason] = window.skip_reason
      check[:skip_reason].nil?
    end

    private

    def parse_run_frequency(frequency)
      case frequency.to_s.downcase
      when /(\d+)\s+times?\s+per\s+(day|hour)/i
        max_runs, period = $1.to_i, $2
        if max_runs <= 0
          raise ArgumentError, "Number of runs must be positive"
        end
        if max_runs > 1000
          raise ArgumentError, "Maximum 1000 runs per period allowed"
        end
        { max_runs: max_runs, period: period }
      else
        raise ArgumentError, "Unsupported frequency format. Use 'N times per day' or 'N times per hour'"
      end
    end

    def current_period(rate, now = Time.current)
      now.strftime(rate[:period] == "day" ? "%Y-%m-%d" : "%Y-%m-%d-%H")
    end

    def next_period_start(rate, now = Time.current)
      case rate[:period]
      when 'day'
        now.tomorrow.beginning_of_day
      when 'hour'
        now.beginning_of_hour + 1.hour
      else
        raise ArgumentError, "Unsupported period: #{rate[:period]}"
      end
    end
  end

  class CheckRunner
    def make_sure(condition, message = nil)
      if condition
        { success: true, message: message || "Check passed" }
      else
        raise CheckFailedError.new(message || "Check failed")
      end
    end

    def expect(actual)
      Expectation.new(actual)
    end
  end

  class Expectation
    def initialize(actual)
      @actual = actual
    end

    def to_eq(expected)
      if @actual == expected
        { success: true, message: "Got: #{@actual || 'nil'}" }
      else
        raise CheckFailedError.new("Expected #{expected} to equal #{@actual || 'nil'} but it doesn't")
      end
    end

    def to_be_greater_than(expected)
      if @actual > expected
        { success: true, message: "Got: #{@actual || 'nil'} (> #{expected})" }
      else
        raise CheckFailedError.new("We were expecting #{@actual || 'nil'} to be greater than #{expected} but it's not")
      end
    end

    def to_be_less_than(expected)
      if @actual < expected
        { success: true, message: "Got: #{@actual || 'nil'} (< #{expected})" }
      else
        raise CheckFailedError.new("We were expecting #{@actual || 'nil'} to be less than #{expected} but it's not")
      end
    end

    # Add more expectations as needed
  end

  class CheckFailedError < StandardError; end

  def self.configuration
    @configuration ||= Configuration.new
  end

  def self.configure
    yield(configuration)
  end
end
