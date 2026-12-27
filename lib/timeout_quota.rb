# frozen_string_literal: true

module VerificationModes
  # Resolve failed calls and deadlines before grading. Only the current
  # process's own HTTP diagnostic can establish provider exhaustion.
  module TimeoutQuota
    THROTTLE = /\b(?:quota(?:_\w+)?|429|resource_exhausted|rate[ _-]?limit\w*|too many requests)\b/i
    LOGS = { "solver" => "agent.log", "critic" => "critic.log", "revision" => "revision.log" }.freeze
    HTTP = { "code_kind" => "http", "error_code" => 429, "status" => "RESOURCE_EXHAUSTED" }.freeze
    module_function

    # agy writes AGY_ERROR on stderr, merged with its NDJSON stream.
    # Never combine fields from different records or inspect tool/model text.
    def signal(output)
      return :uncertain unless output
      found = suspect = conflict = false
      output.each_line do |line|
        text = line.strip
        tagged = text.start_with?("AGY_ERROR:")
        json = text.delete_prefix("AGY_ERROR:").strip
        event = json.start_with?("{") ? JSON.parse(json) : nil
        unless event.is_a?(Hash)
          conflict = true if tagged
          suspect ||= THROTTLE.match?(text)
          next
        end
        case event["event"]
        when nil, "error", "warning", "retry"
          diag = event["event"] == "error" && event["error"].is_a?(Hash) ? event["error"] : event
          if tagged || diag.key?("error_code") || diag.key?("code_kind") || diag.key?("status")
            if diag.slice(*HTTP.keys).eql?(HTTP) && [nil, "error"].include?(event["event"])
              found = true
            else
              conflict = true
            end
          end
          suspect ||= event["event"] == "error" || THROTTLE.match?(text)
        when "result"
          conflict = true unless event.dig("result", "status") == "ERROR"
          suspect = true
        end
      rescue JSON::ParserError, TypeError
        conflict = true if tagged || THROTTLE.match?(text)
      end
      return :uncertain if conflict
      return :exhausted if found

      suspect ? :uncertain : :none
    end

    def valid_windows?(windows, at)
      return false unless windows.is_a?(Array) && windows.size == 2
      return false unless windows.all? { |w| w.is_a?(Hash) } && windows.map { |w| w[:label] }.sort == %w[5h weekly]
      windows.all? do |w|
        w[:remaining_pct].is_a?(Integer) && (0..100).cover?(w[:remaining_pct]) &&
          w[:reset_at].is_a?(String) && w[:reset_at].match?(/(?:Z|[+-]\d\d:\d\d)\z/) && Time.iso8601(w[:reset_at]) > at
      end
    rescue KeyError, TypeError, ArgumentError
      false
    end

    def decision(signal, before, limits, at, timeout:)
      return :ambiguous unless valid_windows?(before, at) && valid_windows?(limits, at)
      return :ambiguous if before.any? { |w| w[:remaining_pct].zero? }
      empty = limits.any? { |w| w[:remaining_pct].zero? }
      return :quota if signal == :exhausted && empty
      return :ordinary if timeout && !empty && signal == :none

      :ambiguous
    end

    def check(response, task, invocation, artifacts, phase)
      timeout = response.outcome.agent_timeout?
      return response unless timeout || response.error? || (invocation && invocation.exit_code != 0)

      VerificationModes.phase(:checking)
      before = Thread.current[:verification_preflight]
      started = Time.now.utc
      limits = begin
        Provider.quota(task.config)
      rescue StandardError
        nil
      end
      now = Time.now.utc
      limits = nil unless now >= started && valid_windows?(limits, now)
      Thread.current[:verification_control]&.event(:quota, windows: limits, measured: now.to_i) if limits
      diagnostic = signal(invocation&.output)
      verdict = decision(diagnostic, before, limits, now, timeout:)
      checks = JSON.parse(artifacts.fetch("timeout_quota.json", "[]"))
      checks << { phase:, trigger: timeout ? "timeout" : "error", exit_code: invocation&.exit_code,
        signal: diagnostic, http: diagnostic == :exhausted ? HTTP : nil,
        preflight: before, probe_started_at: started.iso8601(6), checked_at: now.iso8601(6),
        windows: limits, decision: verdict }
      artifacts["timeout_quota.json"] = JSON.generate(checks)
      return response if verdict == :ordinary || response.error?

      detail = verdict == :quota ? "Confirmed quota interruption" : "Unresolved CLI interruption"
      response.with(outcome: Lemans::Result::Outcome.new(:agent_error, detail), error: detail)
    end

    # Called only after verification of the receipt. Recompute at the time
    # of the saved probe, never against a later quota balance on resume.
    def archived_decision(dir)
      file = File.join(dir, "timeout_quota.json")
      return unless File.file?(file)
      notes = JSON.parse(File.read(file), symbolize_names: true)
      raise unless notes.is_a?(Array) && notes.one?
      note = notes.first
      return :ambiguous unless note[:decision] == "quota"
      checked = Time.iso8601(note.fetch(:checked_at))
      raise unless Time.iso8601(note.fetch(:probe_started_at)) <= checked && %w[error timeout].include?(note[:trigger])
      raise unless note[:preflight] == JSON.parse(File.read(File.join(dir, "preflight.json")), symbolize_names: true)
      log = File.join(dir, LOGS.fetch(note.fetch(:phase)))
      evidence = signal(File.read(log))
      raise unless evidence == :exhausted && note[:signal] == "exhausted" && note[:http] == HTTP.transform_keys(&:to_sym)
      raise unless decision(evidence, note[:preflight], note[:windows], checked, timeout: false) == :quota
      :quota
    end
  end
end
