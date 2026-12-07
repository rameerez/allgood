module Allgood
  class HealthcheckController < BaseController
    def index
      @results = Allgood.run_checks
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
  end
end
