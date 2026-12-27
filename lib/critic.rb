# frozen_string_literal: true

require_relative "review_workspace"

module VerificationModes
  class Reviewer < AntigravityAgent
    include Provider::Subscription

    def self.prompt(task)
      <<~PROMPT
        Independently review the implementation of this ticket in /app. Inspect the local
        changes with git diff --cached --binary and consult the rest of the project as useful.
        The project is read-only. You may run diagnostics and visible tests. Use /tmp for scratch files.
        Look for concrete defects, regressions and missing requirements.
        If there are no confirmed objections, reply with the single word APPROVED.
        Otherwise return only the objections. For each, use these four lines in order.
        Location: file and line or identifiable code
        Trigger: conditions under which the problem occurs
        Impact: observable consequence
        Fix: suggested correction

        === TICKET ===
        #{task.instruction}
      PROMPT
    end

    # This validates the presence of a complete report. Validity of the
    # underlying objections still requires the planned manual assessment.
    def self.verdict(text)
      return "approved" if text == "APPROVED"
      labels = text.lines.filter_map do |line|
        line[/\A[\s*>#\d.)-]*(location|trigger|impact|fix)[*\s]*:[*\s]*[^*\s]/i, 1]&.downcase
      end
      return if labels.empty? || labels.each_slice(4).any? { |group| group != %w[location trigger impact fix] }
      "objections"
    end

    def review(task, env, prompt, &log)
      install(task, env)
      Tempfile.create("review") do |file|
        file.puts JSON.generate(event: "user", message: { role: "user", content: prompt })
        file.flush
        env.upload(file.path, "/run/review-prompt")
      end
      run(task, env, &log)
    end

    private

    def command_for(_task, _id)
      args = ["agy", "--mode=accept-edits", "--dangerously-skip-permissions", "--disable-slash-commands",
              "--output-format", "stream-json", "--print-timeout", "0", "--model", model, "--input-format", "stream-json"]
      "cd /app && #{subscription_command(args, workspace: false)} < /run/review-prompt"
    end
  end

  module Critic
    def run_mode6_with_critic(task, env, initial, artifacts)
      response = initial
      report = { "initial_status" => initial.outcome.status.to_s, "initial_usage" => initial.usage.to_h,
                 "elapsed_before_critic_s" => (clock - @start).round(3), "status" => "skipped_initial_error" }
      return initial if initial.error?

      workdir = task.environment.workdir
      patch = artifacts["critic_initial.patch"] = capture_working_diff(env, workdir)
      report["patch_sha256"] = Digest::SHA256.hexdigest(patch)
      if patch.empty?
        report["status"] = "skipped_empty_diff"
        return initial
      end
      report["status"] = "no_review_time"
      return initial if initial.outcome.agent_timeout? || !env.remaining.positive?

      prompt = Reviewer.prompt(task)
      reviewer = Reviewer.new(profile:, model:)
      before = ReviewWorkspace.tree(env)
      return initial unless env.remaining.positive?
      report["status"] = "preparation_timeout"
      review_usage = nil
      setup_at = clock
      VerificationModes.phase(:review_setup)
      Provider.review_sandbox(task) do |other, connect|
        timed_env = TimedEnvironment.new(other, @deadline, method(:clock))
        begin
          raise DeadlineExpired unless env.remaining.positive?
          ReviewWorkspace.prepare(other, patch, @review_base, before, report)
          raise DeadlineExpired unless env.remaining.positive?
          connect.call
        ensure
          @phases["intervals"] << { "phase" => "review_setup", "start_s" => (setup_at - @start).round(4),
            "duration_s" => (clock - setup_at).round(4) }
        end
        raise DeadlineExpired unless env.remaining.positive?
        check = timed(:critic) do
          reviewer.review(task, timed_env, prompt) { |stream| artifacts["critic.log"] = stream.read }
        end
        check = TimeoutQuota.check(check, task, timed_env.timeout_output, artifacts, :critic)
        review_usage = check.usage
        response = initial.with(usage: initial.usage + review_usage)
        raw = JSON.parse(check.raw_result)
        artifacts["critic_session.json"] = check.raw_result
        report["prompt_sha256"] = Digest::SHA256.hexdigest(prompt)
        entries = raw.fetch("transcript")
        report.merge!("usage" => raw["usage"], "models" => VerificationModes.models(raw), "cli_version" => raw["version"],
          "tool_calls" => Delivery.sessions(raw).values.sum { |c| c["transcript"].sum { |item| Array(item["tool_calls"]).size } },
          "complete_prompt" => Delivery.received?(entries, 0, prompt),
          "independent" => (Delivery.sessions(raw).keys & Delivery.sessions(JSON.parse(initial.raw_result)).keys).empty?,
          "unchanged" => ReviewWorkspace.tree(other) == before && ReviewWorkspace.tree(env) == before)
        raise check.error if check.error?
        raise "Review integrity violation" unless report["unchanged"] && report["independent"]
        raise "Unexpected critic model" unless report["models"] == [model] || (check.outcome.agent_timeout? && report["models"].empty?)
        if check.outcome.agent_timeout?
          report["status"] = "review_timeout"
          return response
        end
        raise "Incomplete reviewer prompt" unless report["complete_prompt"]
        text = raw.fetch("streams").last.reverse.find { |r| r["event"] == "result" }&.dig("result", "response").to_s.strip
        verdict = Reviewer.verdict(text)
        raise "Missing or incomplete reviewer verdict" unless verdict
        report["critique"] = text
        report["verdict"] = verdict
      end

      if report["verdict"] == "approved"
        report["status"] = "completed_approved"
        return response
      end
      report["status"] = "no_revision_time"
      return response unless env.remaining.positive?
      text = <<~PROMPT
        An independent reviewer inspected your implementation. Evaluate these observations
        against the ticket, address justified issues and run the visible tests as useful.

        #{report.fetch("critique")}
      PROMPT
      revised = revise(task, env, initial, text)
      report["status"] = revised.error? ? "revision_error" : "revision_triggered"
      report["revision_status"] = revised.outcome.status.to_s
      revised.with(usage: revised.usage + review_usage)
    rescue DeadlineExpired
      response
    rescue StandardError => e
      report["status"] = "review_error"
      detail = "Critic unavailable: #{e.message[0, 500]}"
      report["critic_error"] = detail
      failure(response, detail)
    ensure
      if report
        report["remaining_s"] = [env.remaining, 0].max.round(3)
        artifacts["critic.json"] = JSON.pretty_generate(report)
      end
    end
  end
end
