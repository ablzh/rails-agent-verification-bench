# frozen_string_literal: true

module VerificationModes
  # Lemans normally grades the patch left at a deadline. Resolve quota
  # uncertainty while the only available evidence is the agent session.
  module TimeoutQuota
    AMBIGUOUS = "Ambiguous quota at agent timeout"
    THROTTLE = /\b(?:quota(?:_\w+)?|429|resource_exhausted|rate[ _-]?limit\w*|too many requests)\b/i
    module_function

    # agy 1.6.4 can emit a standalone HTTP diagnostic immediately before
    # its failed result. Never search a response, prompt or tool payload.
    def diagnostics(event)
      return [] unless event.is_a?(Hash)
      case event["event"]
      when "error", "warning", "retry"
        error = event["error"]
        fields = event.values_at("message", "code", "status", "short_error", "error_code")
        fields + (error.is_a?(Hash) ? error.values_at("message", "code", "status") : [error])
      when "result"
        result = event["result"]
        result.is_a?(Hash) && result["status"] == "ERROR" ? [result["error"]] : []
      when nil
        return [] unless event["code_kind"] == "http" && event["error_code"] == 429
        [event["short_error"], event["status"], 429]
      else
        []
      end
    end

    # A timed-out CLI can leave diagnostics outside its JSON stream. Limit
    # attribution to this invocation and never search the agent's transcript.
    def signal(output)
      signal = :none
      output.each_line do |line|
        event = AntigravityAgent::Session.record(line)
        # Docker merges stderr and stdout. Inspect any diagnostic outside
        # the JSON object, even on lines shared with a non-error event.
        plain = event ? line.sub(/\{".*\}/, "") : line
        return :explicit if Provider::QUOTA_REJECTION.match?(plain)
        signal = :uncertain if THROTTLE.match?(plain)
        messages = diagnostics(event).filter_map { |v| v.to_s if v.is_a?(String) || v.is_a?(Integer) }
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
