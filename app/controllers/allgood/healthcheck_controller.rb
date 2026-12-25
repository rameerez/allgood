require 'timeout'

module Allgood
  class HealthcheckController < BaseController
    def index
      @results = run_checks
      @status = @results.all? { |r| r[:success] } ? "ok" : "error"
      status_code = @status == "ok" ? :ok : :service_unavailable

      respond_to do |format|
        format.html { render :index, status: status_code }
        format.json { render json: { status: @status, checks: @results }, status: status_code }
      end
    rescue StandardError => e
      # Log the error
      Rails.logger.error "Allgood Healthcheck Error: #{e.message}\n#{e.backtrace.join("\n")}"

      # Return a minimal response
      @results = [{ name: "Healthcheck Error", success: false, message: "Internal error occurred", duration: 0 }]
      @status = "error"

      respond_to do |format|
        format.html { render :index, status: :internal_server_error }
        format.json { render json: { status: @status, checks: @results }, status: :internal_server_error }
      end
    end

    private

    def run_checks
      Allgood.configuration.checks.map do |check|
        if check[:status] == :skipped
          {
            name: check[:name],
            success: true,
            skipped: true,
            message: check[:skip_reason],
            duration: 0
          }
        else
          # The registered check is shared between concurrent requests.
          run_single_check(check.dup)
        end
      end
    end

    def run_single_check(check)
      unless Allgood.configuration.should_run_check?(check)
        last_result = check[:window].last_result
        message = check[:skip_reason]
        if last_result
          status_info = "Last check #{last_result[:success] ? 'passed' : 'failed'} #{helpers.time_ago_in_words(last_result[:time])} ago: #{last_result[:message]}"
          message = "#{message}. #{status_info}"
        end

        return {
          name: check[:name],
          success: last_result ? last_result[:success] : false,
          skipped: true,
          message: message,
          duration: 0
        }
      end

      start_time = Time.now
      begin
        result = Timeout.timeout(check[:timeout]) do
          check_result = Allgood.configuration.run_check(&check[:block])
          { success: check_result[:success], message: check_result[:message] }
        end
      rescue Timeout::Error, Allgood::CheckFailedError, StandardError => e
        error_message = case e
        when Timeout::Error
          "Check timed out after #{check[:timeout]} seconds"
        when Allgood::CheckFailedError
          e.message
        else
          "Error: #{e.message}"
        end

        result = { success: false, message: error_message }
      end
      check[:window]&.record(result)

      {
        name: check[:name],
        success: result[:success],
        message: result[:message],
        duration: ((Time.now - start_time) * 1000).round(1)
      }
    end
  end
end
