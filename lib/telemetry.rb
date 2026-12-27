# frozen_string_literal: true

require_relative "session_evidence"
require_relative "process_metrics"

module VerificationModes
  module Telemetry
    def collect_metadata!(task, env, workdir, response, artifacts)
      raw = JSON.parse(response.raw_result)
      tampered = @hashes.filter_map do |path, sha|
        path.delete_prefix("#{workdir}/") if remote_sha256(env, path) != sha
      end
      download_dir_artifacts(env, SNAP_DIR, "verify", artifacts) if [3, 4, 5].include?(mode_number)
      download_dir_artifacts(env, HOOK_DIR, "hooks", artifacts) if [4, 5].include?(mode_number)
      verify = read_events(artifacts, "verify")
      hooks = read_events(artifacts, "hooks")
      installed = mode_number == 2 ? @stratum[:skills] : []
      reads = Delivery.skills(raw, installed, workdir)
      reports = verify + hooks.select { |h| h["checkers"] }
      revision_start = JSON.parse(artifacts.fetch("phases.json", "{}"))["revision_start"]
      occurrences = Delivery.trace(raw, reports, revision_start:, hooks:)
      ProcessMetrics.delivery_time(occurrences, @phases, hooks)
      artifacts["delivery.json"] = JSON.pretty_generate(occurrences)
      unconfirmed = occurrences.select { |f| f["receipts"].empty? && f["phase"] != "final" }
      messages = Delivery.messages(raw, revision_start)
      complete = reports.select do |report|
        id = report["snapshot_id"]
        messages.any? { |m| m["lines"].any? { |line| line.start_with?("[Verification #{id}]") } } &&
          unconfirmed.none? { |f| f["id"] == id }
      end
      delivered = complete.select { |item| item["phase"] == "hook" }.map { |item| item["snapshot_id"] }
      verify_delivered = complete.reject { |item| item["phase"] == "hook" }.map { |item| item["snapshot_id"] }
      last = verify.last
      edited = last["patch_sha256"] != Digest::SHA256.hexdigest(capture_working_diff(env, workdir)) if last
      sessions = [raw]
      sessions << JSON.parse(artifacts["critic_session.json"]) if artifacts["critic_session.json"]
      counters = SessionEvidence.summary(sessions)
      artifacts["resources.json"] = JSON.pretty_generate(counters)
      if mode_number == 3
        coverage = measure_sorbet_coverage(env)
        artifacts["types.json"] = JSON.pretty_generate(coverage)
      end
      artifacts["mode_meta.json"] = JSON.pretty_generate(
        mode_number: mode_number, mode_name: name, task: task.name, stratum: @stratum[:slug],
        cli_version: raw["version"], models: VerificationModes.models(raw), thinking_tokens: counters["thinking_tokens"],
        known_thinking_tokens: counters["known_thinking_tokens"], missing_thinking_sessions: counters["missing_thinking_sessions"],
        native_checks: ProcessMetrics.before_submission(raw, @phases),
        review_calls: (ProcessMetrics.review(sessions.last, artifacts["critic_initial.patch"]) if sessions.size == 2),
        installed_skills: installed, skills_read: reads.map { |r| r["skill"] }.uniq, skill_reads: reads,
        tampered_files: tampered, delivered_ids: delivered, verify_delivered_ids: verify_delivered, delivery_unconfirmed: unconfirmed.map { |f| f.values_at("id", "number") },
        blocked_writes: hooks.count { |e| e["event"] == "write_blocked" },
        hook_errors: hooks.select { |e| e.fetch("event").match?(/_error$|_timeout$/) },
        edited_after_verify: edited, sorbet_coverage: coverage&.except("user_rbi")
      )
    end

    def read_events(artifacts, prefix)
      artifacts.fetch("#{prefix}/events.jsonl", "").lines.map { |line| JSON.parse(line) }
    end

    def measure_sorbet_coverage(env)
      cmd = %q{ruby -r/opt/verify/checks/type_check -e 'puts JSON.generate(TypeCheck.coverage)'}
      JSON.parse(env.exec!(Provider.run_as_solver("/home/solver", cmd)).output)
    end
  end
end
