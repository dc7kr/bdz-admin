# Readiness check used by the Docker HEALTHCHECK and uptime monitors.
# Unlike the default /up endpoint (process is alive) this also verifies
# that the backing services MySQL, MongoDB and Redis are reachable.
#
# Inherits from ActionController::Base on purpose to skip the Devise,
# locale and member-level filters of ApplicationController.
class HealthController < ActionController::Base
  CHECKS = {
    mysql: -> { ActiveRecord::Base.connection.execute("SELECT 1") },
    mongodb: -> { Mongoid.default_client.database.command(ping: 1) },
    redis: -> { Sidekiq.redis { |conn| conn.call("PING") } }
  }.freeze

  def show
    results = CHECKS.transform_values { |check| run_check(check) }
    healthy = results.values.all? { |result| result == "ok" }

    render json: { status: healthy ? "ok" : "error", checks: results },
           status: healthy ? :ok : :service_unavailable
  end

  private

  def run_check(check)
    check.call
    "ok"
  rescue StandardError => e
    Rails.logger.error("Health check failed: #{e.class}: #{e.message}")
    "error: #{e.class}"
  end
end
