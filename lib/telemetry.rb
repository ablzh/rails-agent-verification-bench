# frozen_string_literal: true

module VerificationModes
  module Telemetry
    def collect_metadata!(task, env, workdir, response, artifacts)
      raw = JSON.parse(response.raw_result)
      tampered = @hashes.filter_map do |path, sha|
        path.delete_prefix("#{workdir}/") if remote_sha256(env, path) != sha
      end
      download_dir_artifacts(env, SNAP_DIR, "verify", artifacts) if [3, 4].include?(mode_number)
      download_dir_artifacts(env, HOOK_DIR, "hooks", artifacts) if mode_number == 5
      if mode_number == 5
        blocked = read_events(artifacts, "hooks").select { |e| e["event"] == "write_blocked" }
        tampered << "blocked_protected_write" if blocked.any?
      end
      verify = read_events(artifacts, "verify")
      hooks = read_events(artifacts, "hooks")
      installed = mode_number == 2 ? @stratum[:skills] : []
      transcript = raw.fetch("transcript")
      generated = hooks.select { |item| item["event"] == "diagnostic_generated" }.map { |item| item.fetch("diag_id") }
      candidates = hooks.select { |item| item["event"] == "diagnostic_delivered" }.map { |item| item.fetch("diag_id") }
      messages = transcript.select { |item| item["type"] == "SYSTEM_MESSAGE" }.map { |item| item.fetch("content") }
      delivered = candidates.uniq.select { |id| messages.any? { |m| m.include?("[Verification Hook #{id}]") } }
      tool_output = transcript.select { |item| item["type"] == "GENERIC" }.map { |item| item["content"].to_s }
      verify_delivered = verify.map { |v| v["snapshot_id"] }.select { |id| tool_output.any? { |m| m.include?("[Verification #{id}]") } }
      last = verify.last
      edited = last["patch_sha256"] != Digest::SHA256.hexdigest(capture_working_diff(env, workdir)) if last
      thinking = raw.dig("usage", "thinking_tokens")
      review = JSON.parse(artifacts.fetch("critic.json", "{}"))
      if review["usage"]
        part = review.dig("usage", "thinking_tokens")
        thinking = thinking + part if thinking && part
        thinking = nil unless part
      end

      artifacts["mode_meta.json"] = JSON.pretty_generate(
        mode_number: mode_number, mode_name: name, task: task.name, stratum: @stratum[:slug],
        cli_version: raw["version"], models: VerificationModes.models(raw), thinking_tokens: thinking,
        installed_skills: installed, skills_read: skill_reads(transcript, installed, workdir),
        tampered_files: tampered, delivered_ids: delivered, verify_delivered_ids: verify_delivered, delivery_unconfirmed: generated.uniq - delivered,
        hook_errors: hooks.select { |e| e.fetch("event").match?(/_error$|_timeout$/) },
        edited_after_verify: edited, sorbet_coverage: (measure_sorbet_coverage(env) if mode_number == 3)
      )
    end

    def read_events(artifacts, prefix)
      artifacts.fetch("#{prefix}/events.jsonl", "").lines.map { |line| JSON.parse(line) }
    end

    def skill_reads(transcript, installed, workdir)
      reads = []
      transcript.each_with_index do |item, index|
        next unless item["type"] == "PLANNER_RESPONSE"
        Array(item["tool_calls"]).each_with_index do |call, offset|
          next unless call["name"] == "read_file" && call.dig("args", "Path")
          reply = transcript[index + offset + 1]
          next unless reply && reply["type"] == "GENERIC" && reply["status"] == "DONE" && reply["content"].to_s.match?(/Showing lines|Total Lines/i)
          reads << File.expand_path(call.dig("args", "Path"), workdir)
        end
      end
      installed.select { |s| reads.include?("#{workdir}/.agent/skills/#{s}/SKILL.md") }
    end

    def measure_sorbet_coverage(env)
      script = <<~'RUBY'
        require "json"
        require "open3"
        base = File.read("/run/verification-base").strip
        out, st = Open3.capture2("git", "ls-files", "-co", "--exclude-standard", "-z", "--", "*.rb")
        abort unless st.success?
        current = out.split("\0").uniq.select { |p| File.file?(p) && !File.symlink?(p) && !p.start_with?("sorbet/") }
        changed, st = Open3.capture2("git", "diff", "--name-only", "-z", base, "--", "*.rb")
        abort unless st.success?
        untracked, st = Open3.capture2("git", "ls-files", "-o", "--exclude-standard", "-z", "--", "*.rb")
        abort unless st.success?
        files = current & (changed.split("\0") + untracked.split("\0"))
        exclusions = File.readlines("sorbet/config", chomp: true).grep(/^--ignore=/).map { |x| x.split("=", 2).last }
        included = files.reject { |path| exclusions.any? { |e| path.start_with?(e) } }
        typed = included.count { |p| File.foreach(p).take(5).any? { |l| l.match?(/^\s*#\s*typed:\s*(true|strict|strong)\b/) } }
        puts JSON.generate(changed_rb_files: files.size, excluded: files.size - included.size, typed_true_or_above: typed)
      RUBY
      JSON.parse(env.exec!("setpriv --reuid=solver --regid=solver --init-groups env HOME=/home/solver ruby -e #{Shellwords.escape(script)}").output)
    end
  end
end
