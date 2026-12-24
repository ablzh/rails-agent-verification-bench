# frozen_string_literal: true

module VerificationModes
  # Lemans normally grades the patch left at a deadline. Resolve quota
  # uncertainty while the only available evidence is the agent session.
  module TimeoutQuota
    AMBIGUOUS = "Ambiguous quota at agent timeout"
    THROTTLE = /\b(?:quota(?:_\w+)?|429|resource_exhausted|rate[ _-]?limit\w*|too many requests)\b/i
    REJECTION_LINE = /\A(?:error:\s*)?(?:model )?#{Provider::QUOTA_REJECTION}[.!]?\z/i
    module_function

    # A timed-out CLI can leave diagnostics outside its JSON stream. Limit
    # attribution to this invocation and never search the agent's transcript.
    def signal(output)
      signal = :none
      output.each_line do |line|
        event = AntigravityAgent::Session.record(line)
        # Docker merges stderr and stdout. Inspect any diagnostic outside
        # the JSON object, even on lines shared with a non-error event.
        plain = event ? line.sub(/\{".*\}/, "") : line
        return :explicit if plain.strip.match?(REJECTION_LINE)
        signal = :uncertain if THROTTLE.match?(plain)
        next unless event && %w[error warning retry].include?(event["event"])

        error = event["error"]
        fields = event.values_at("message", "code", "status")
        fields.concat(error.is_a?(Hash) ? error.values_at("message", "code", "status") : [error])
        messages = fields.filter_map { |value| value.to_s if value.is_a?(String) || value.is_a?(Integer) }
        return :explicit if messages.any? { |s| Provider::QUOTA_REJECTION.match?(s) }
        signal = :uncertain if messages.any? { |s| THROTTLE.match?(s) }
      end
      signal
    end

    def check(response, task, output, artifacts, phase)
      return response unless response.outcome.agent_timeout? || output

      VerificationModes.phase(:checking)
      before = Thread.current[:verification_preflight]
      limits = begin
        Provider.quota(task.config)
      rescue StandardError
        nil # No trustworthy reading. Preserve the session and stop.
      end
      now = Time.now.utc
      Thread.current[:verification_control]&.event(:quota, windows: limits, measured: now.to_i) if limits
      signal = output && signal(output)
      expired = !before || before.any? { |window| Time.iso8601(window.fetch(:reset_at)) <= now }
      depleted = limits&.any? { |window| window.fetch(:remaining_pct).zero? }
      decision = if depleted && signal == :explicit
        :quota
      elsif !limits || depleted || expired || signal != :none || !response.outcome.agent_timeout?
        :ambiguous
      else
        :ordinary
      end
      checks = JSON.parse(artifacts.fetch("timeout_quota.json", "[]"))
      checks << { phase:, signal:, preflight: before, checked_at: now.iso8601, windows: limits, decision: }
      artifacts["timeout_quota.json"] = JSON.generate(checks)
      return response if decision == :ordinary

      detail = decision == :quota ? "Model quota exhausted at #{phase} timeout" : AMBIGUOUS
      response.with(outcome: Lemans::Result::Outcome.new(:agent_error, detail), error: detail)
    end
  end
end
