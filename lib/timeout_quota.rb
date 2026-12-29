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
    def signal(output, interrupted: false)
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
          next if interrupted && !tagged && event["result"] == interrupted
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

    # A CLI can write a final ERROR while handling TERM. Only the timer
    # supervising this invocation can distinguish expiry from a child exit.
    def fired?(timer)
      timer && timer[:fired] == true && timer[:limit_s].positive? &&
        timer[:elapsed_s] + 0.001 >= timer[:limit_s] # Lemans rounds to milliseconds
    end

    def interrupted_result(raw)
      id = raw["conversation_id"]
      events = raw["streams"]&.last
      return unless id.is_a?(String) && !id.empty? && events.is_a?(Array) &&
        events.select { |e| e["event"] == "init" }.map { |e| e["conversation_id"] } == [id]
      finals = events.select { |e| e["event"] == "result" }
      return unless finals.one? && finals.first == events.last
      final = finals.first["result"]
      return unless final.is_a?(Hash) && final.values_at("conversation_id", "status", "finished_reason") == [id, "ERROR", "interrupted"]
      return if THROTTLE.match?(final["error"].to_s) || final.key?("error_code") || final.key?("code_kind")

      final
    end

    def decision(signal, before, limits, at, timeout:)
      Provider.validate_quota!(before, at)
      Provider.validate_quota!(limits, at)
      return :ambiguous unless before.all? { |w| w[:remaining_pct]&.positive? }
      empty = limits.any? { |w| w[:remaining_pct] == 0 }
      return :quota if signal == :exhausted && empty
      return :ordinary if timeout && !empty && signal == :none

      :ambiguous
    rescue Provider::QuotaError
      :ambiguous
    end

    def check(response, task, invocation, artifacts, phase)
      return response unless response.outcome.agent_timeout? || response.error? || (invocation && invocation.exit_code != 0)

      VerificationModes.phase(:checking)
      before = Thread.current[:verification_preflight]
      started = Time.now.utc
      begin
        reading = Provider.quota(task.config)
        now = Time.now.utc
        raise Provider::QuotaError, "Clock moved backwards during quota probe" if now < started
        limits = Provider.validate_quota!(reading, now)
      rescue Provider::QuotaError => error
        probe_error = error.message
      rescue StandardError
        probe_error = "Quota probe unavailable"
      end
      now ||= Time.now.utc
      Thread.current[:verification_control]&.event(:quota, windows: limits, measured: now.to_i) if limits
      timer = invocation&.timer
      expired = invocation&.exit_code == 124 && fired?(timer)
      raw = JSON.parse(response.raw_result) if expired && response.error? && response.raw_result
      interrupted = interrupted_result(raw) if raw && raw["exit_code"] == 124
      timeout = expired && (response.outcome.agent_timeout? || interrupted)
      diagnostic = signal(invocation&.output, interrupted:)
      verdict = decision(diagnostic, before, limits, now, timeout:)
      checks = JSON.parse(artifacts.fetch("timeout_quota.json", "[]"))
      checks << { phase:, trigger: timeout ? "timeout" : "error", exit_code: invocation&.exit_code,
        timer:, adapter_outcome: response.outcome.status, signal: diagnostic, http: diagnostic == :exhausted ? HTTP : nil,
        preflight: before, probe_started_at: started.iso8601(6), checked_at: now.iso8601(6),
        windows: limits, probe_error:, decision: verdict }
      artifacts["timeout_quota.json"] = JSON.generate(checks)
      if verdict == :ordinary && interrupted
        raw["adapter"] = raw.slice("outcome", "error")
        raw.merge!("outcome" => "agent_timeout", "error" => nil)
        return response.with(outcome: Lemans::Result::Outcome.new(:agent_timeout), error: nil, raw_result: JSON.generate(raw))
      end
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
      raise unless !note[:probe_error] && Time.iso8601(note.fetch(:probe_started_at)) <= checked && %w[error timeout].include?(note[:trigger])
      raise unless note[:preflight] == JSON.parse(File.read(File.join(dir, "preflight.json")), symbolize_names: true)
      log = File.join(dir, LOGS.fetch(note.fetch(:phase)))
      evidence = signal(File.read(log))
      raise unless evidence == :exhausted && note[:signal] == "exhausted" && note[:http] == HTTP.transform_keys(&:to_sym)
      raise unless decision(evidence, note[:preflight], note[:windows], checked, timeout: false) == :quota
      :quota
    end
  end
end
