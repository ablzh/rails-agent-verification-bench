# frozen_string_literal: true

# Registers the 6 controlled verification modes on top of lemans v2's
# AntigravityAgent extension:
#   mode1-baseline | mode2-skills | mode3-sorbet | mode4-batch | mode5-hooks | mode6-critic
#
# Usage:
#   bundle exec lemans -r ./lib/modes.rb run --bench work/bench \
#     --agent mode4-batch --model gemini-4-neon#high --task ft-card-reactions

require "digest"
require "fileutils"
require "json"
require "shellwords"
require "tempfile"
require "yaml"
require "lemans"

require File.join(Gem::Specification.find_by_name("lemans").gem_dir, "examples/antigravity")

module VerificationModes
  ROOT = File.expand_path("..", __dir__)
  STRATA = YAML.safe_load_file(File.join(ROOT, "modes/strata.yml")).fetch("strata")
  BACKUP_DIR = "/run/verify-backup"
  SNAP_DIR = "/run/verify-snapshots"
  HOOK_DIR = "/run/verify-hooks"
  CRITIC_HOME = "/run/lemans-critic/home"
  CRITIC_CONFIG = "#{CRITIC_HOME}/.gemini/antigravity-cli"
  CRITIC_EMPTY_DIR = "/run/lemans-critic/empty"
  MODE6_HANDOFF_SECONDS = 75 * 60

  MODE_FILES = {
    1 => "modes/agents_md/mode1_baseline.md",
    2 => "modes/agents_md/mode2_skills.md",
    3 => "modes/agents_md/mode3_sorbet.md",
    4 => "modes/agents_md/mode4_batch.md",
    5 => "modes/agents_md/mode5_hooks.md",
    6 => "modes/agents_md/mode6_critic.md"
  }.freeze

  def self.stratum_for(task_name)
    STRATA.each do |slug, cfg|
      if cfg.fetch("tasks").any? { |t| t.fetch("id") == task_name }
        return { slug: slug, skills: cfg.fetch("skills") }
      end
    end
    { slug: "unknown", skills: [] }
  end

  class BaseAgent < AntigravityAgent
    def run(task, environment, history: nil, &log_collector)
      @override_timeout = nil
      @revision_prompt = nil
      workdir = task.environment.workdir
      stratum = VerificationModes.stratum_for(task.name)
      installed_hashes = {}
      extra_artifacts = {}
      response = nil

      prepare_mode!(task, environment, workdir, stratum, installed_hashes)

      begin
        response = if mode_number == 6 && history.nil?
          run_mode6_with_critic(task, environment, workdir, extra_artifacts, &log_collector)
        else
          super
        end
      ensure
        collect_and_cleanup!(task, environment, workdir, stratum, installed_hashes, response, extra_artifacts)
      end

      Lemans::Agent::Response.new(
        outcome: response.outcome,
        usage: response.usage,
        trajectory: response.trajectory,
        error: response.error,
        raw_result: response.raw_result,
        artifacts: (response.artifacts || {}).merge(extra_artifacts)
      )
    end

    private

    def mode_number = self.class::MODE_NUMBER
    def timeout = @override_timeout || super

    def command_for(task, id)
      return super unless @revision_prompt && id

      model_name, effort = model.split("#", 2)
      args = [
        "agy", "--mode=accept-edits", "--dangerously-skip-permissions",
        "--output-format", "stream-json", "--print-timeout", "0",
        "--model", model_name
      ]
      args += ["--effort", effort] if effort
      args += ["--conversation", id, "-p", @revision_prompt]
      "#{PATH}; cd #{Shellwords.escape(task.environment.workdir)} && HOME=#{Session::HOME_DIR} exec #{args.shelljoin}"
    end

    def prepare_mode!(task, env, workdir, stratum, installed_hashes)
      w = Shellwords.escape(workdir)
      env.exec!(<<~SH)
        set -eu
        rm -rf #{BACKUP_DIR} #{SNAP_DIR} #{HOOK_DIR}
        mkdir -p #{BACKUP_DIR} #{SNAP_DIR} #{HOOK_DIR}
        for rel in AGENTS.md saas/AGENTS.md; do
          if [ -f #{w}/"$rel" ]; then
            mkdir -p "#{BACKUP_DIR}/$(dirname "$rel")"
            cp -p #{w}/"$rel" "#{BACKUP_DIR}/$rel"
            rm -f #{w}/"$rel"
          fi
        done
      SH

      agents_md = File.join(ROOT, MODE_FILES.fetch(mode_number))
      upload_and_track(env, agents_md, "#{workdir}/AGENTS.md", installed_hashes)

      case mode_number
      when 2
        stratum[:skills].each do |skill|
          src = File.join(ROOT, "modes/skills/#{skill}/SKILL.md")
          dest_dir = "#{workdir}/.agent/skills/#{skill}"
          env.exec!("mkdir -p #{Shellwords.escape(dest_dir)}")
          upload_and_track(env, src, "#{dest_dir}/SKILL.md", installed_hashes)
        end
      when 3
        env.exec!(<<~SH)
          set -eu
          if [ -d /opt/verify/sorbet-base/sorbet ]; then
            cp -a /opt/verify/sorbet-base/sorbet #{w}/sorbet
          fi
        SH
        install_bin_verify(env, workdir, "sorbet", installed_hashes)
        record_remote_hash(env, "#{workdir}/sorbet/config", installed_hashes)
      when 4
        install_bin_verify(env, workdir, "batch", installed_hashes)
      when 5
        env.exec!("mkdir -p #{Shellwords.escape("#{workdir}/.agents")}")
        upload_and_track(env, File.join(ROOT, "modes/hooks/hooks.json"), "#{workdir}/.agents/hooks.json", installed_hashes)
      end

      # Track baseline hashes of existing checker configs so post-run detects tampering.
      %w[.rubocop.yml config/brakeman.ignore].each do |rel|
        record_remote_hash(env, "#{workdir}/#{rel}", installed_hashes)
      end
    end

    def install_bin_verify(env, workdir, verify_mode, installed_hashes)
      wrapper = <<~SH
        #!/usr/bin/env bash
        set -euo pipefail
        export VERIFY_MODE=#{verify_mode}
        export VERIFY_ROOT=/opt/verify
        export VERIFY_SNAPSHOT_DIR=#{SNAP_DIR}
        exec ruby /opt/verify/checks/bin_verify "$@"
      SH
      write_remote_file(env, "#{workdir}/bin/verify", wrapper)
      env.exec!("chmod +x #{Shellwords.escape("#{workdir}/bin/verify")}")
      installed_hashes["#{workdir}/bin/verify"] = Digest::SHA256.hexdigest(wrapper)
    end

    def run_mode6_with_critic(task, env, workdir, extra_artifacts, &log_collector)
      full_budget = profile.timeout.to_f
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      @override_timeout = full_budget.positive? ? [full_budget, MODE6_HANDOFF_SECONDS].min : MODE6_HANDOFF_SECONDS
      initial = AntigravityAgent.instance_method(:run).bind_call(self, task, env, history: nil, &log_collector)
      @override_timeout = nil

      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      remaining = full_budget.positive? ? full_budget - elapsed : 900.0
      diff = capture_working_diff(env, workdir)

      critic_report = { "mode" => 6, "initial_status" => initial.outcome.status.to_s, "elapsed_before_critic_s" => elapsed.round(1) }

      if initial.error?
        critic_report["status"] = "skipped_initial_error"
        extra_artifacts["critic.json"] = JSON.pretty_generate(critic_report)
        return initial
      elsif diff.strip.empty?
        critic_report["status"] = "skipped_empty_diff"
        extra_artifacts["critic.json"] = JSON.pretty_generate(critic_report)
        return initial
      elsif remaining < 60.0
        critic_report["status"] = "skipped_budget_exhausted"
        extra_artifacts["critic.json"] = JSON.pretty_generate(critic_report)
        return initial
      end

      extra_artifacts["critic_initial.patch"] = diff
      critic_text, critic_usage, critic_err = invoke_diff_only_critic(task, env, diff, [remaining * 0.5, 300.0].min)
      critic_report["critic_error"] = critic_err if critic_err
      critic_report["critique"] = critic_text

      approved = critic_err.nil? && critic_text.to_s.match?(/\A\s*APPROVED\b/i)
      critic_report["verdict"] = critic_err ? "error" : (approved ? "approved" : "objections")

      total_elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      rev_remaining = full_budget.positive? ? full_budget - total_elapsed : 600.0

      if approved || critic_err || critic_text.to_s.strip.empty? || rev_remaining < 45.0
        critic_report["status"] = approved ? "completed_approved" : "completed_no_revision"
        extra_artifacts["critic.json"] = JSON.pretty_generate(critic_report)
        merged_usage = critic_usage ? (initial.usage + critic_usage) : initial.usage
        return Lemans::Agent::Response.new(
          outcome: initial.outcome, usage: merged_usage, trajectory: initial.trajectory,
          error: initial.error, raw_result: initial.raw_result, artifacts: initial.artifacts
        )
      end

      critic_report["status"] = "revision_triggered"
      @revision_prompt = <<~PROMPT
        An independent code reviewer inspected your patch against the feature ticket and raised these objections:

        #{critic_text}

        Address every valid defect cleanly, keep existing behavior intact, and re-run `bin/rails test` before finishing.
      PROMPT
      @override_timeout = rev_remaining
      revised = AntigravityAgent.instance_method(:run).bind_call(self, task, env, history: initial.raw_result, &log_collector)
      @override_timeout = nil
      @revision_prompt = nil

      critic_report["revision_status"] = revised.outcome.status.to_s
      extra_artifacts["critic.json"] = JSON.pretty_generate(critic_report)

      merged_usage = critic_usage ? (revised.usage + critic_usage) : revised.usage
      Lemans::Agent::Response.new(
        outcome: revised.outcome, usage: merged_usage, trajectory: revised.trajectory,
        error: revised.error, raw_result: revised.raw_result, artifacts: revised.artifacts
      )
    end

    def invoke_diff_only_critic(task, env, diff, critic_timeout)
      env.exec!("rm -rf #{CRITIC_HOME} #{CRITIC_EMPTY_DIR} && mkdir -m 700 -p #{CRITIC_CONFIG}/conversations #{CRITIC_EMPTY_DIR}")
      settings = { allowNonWorkspaceAccess: false }
      settings[:modelProvider] = "gemini" if @api_key
      write_remote_file(env, "#{CRITIC_CONFIG}/settings.json", JSON.generate(settings))
      env.upload(@auth_file, "#{CRITIC_CONFIG}/antigravity-oauth-token") if @auth_file

      prompt = <<~PROMPT
        You are an independent Rails senior reviewer. You can see ONLY the feature ticket and the proposed git diff.
        Do not call tools or edit files. Review for:
        1. Missing ticket requirements or edge cases
        2. Database invariants (missing unique indexes, foreign keys, null constraints, unsafe migrations)
        3. Query bugs (N+1 queries in views/controllers/serializers)
        4. Authorization, multi-tenant scoping, SSRF, or security defects
        5. Weakened or deleted application tests

        If the patch has no blocking defects, reply with a single line: APPROVED
        Otherwise reply with concise, actionable bullet points citing file and defect.

        === TICKET ===
        #{task.instruction}

        === DIFF ===
        #{diff[0, 120_000]}
      PROMPT

      model_name, effort = model.split("#", 2)
      args = ["agy", "--mode=plan", "--output-format", "stream-json", "--print-timeout", "0", "--model", model_name]
      args += ["--effort", effort] if effort
      args += ["-p", prompt]
      cmd = "#{PATH}; cd #{CRITIC_EMPTY_DIR} && HOME=#{CRITIC_HOME} exec #{args.shelljoin}"

      run_env = { "AGY_CLI_DISABLE_AUTO_UPDATE" => "true", "GEMINI_API_KEY" => @api_key }.compact
      finished = env.exec(cmd, timeout: critic_timeout, env: run_env)
      events = finished.output.lines.filter_map { |l| Session.record(l) }
      report = events.reverse_each.find { |e| e["event"] == "result" }&.dig("result")
      text = report&.dig("response") || events.reverse_each.filter_map { |e| e["text"] || e.dig("message", "content") }.first.to_s

      # Best-effort usage extraction from critic stream report (exact accounting via trajectory is optional here).
      usage = nil
      if report.is_a?(Hash) && report["usage"].is_a?(Hash)
        u = report["usage"]
        usage = Lemans::Result::Usage.new(
          input_tokens: u["input_tokens"], output_tokens: u["output_tokens"],
          cached_tokens: u["cached_tokens"] || 0, steps: 1,
          estimated_cost_usd: 0.0, billed_cost_usd: (@api_key ? nil : 0.0)
        )
      end

      err = finished.success? ? nil : "critic exited #{finished.exit_code}"
      [text.to_s.strip, usage, err]
    rescue StandardError => e
      ["", nil, e.message]
    ensure
      env.exec("rm -rf /run/lemans-critic")
    end

    def collect_and_cleanup!(task, env, workdir, stratum, installed_hashes, response, extra_artifacts)
      tampered = []
      installed_hashes.each do |remote_path, expected_sha|
        actual = remote_sha256(env, remote_path)
        tampered << remote_path.delete_prefix("#{workdir}/") if actual != expected_sha
      end

      skills_read = []
      if mode_number == 2 && response&.raw_result
        stratum[:skills].each do |skill|
          skills_read << skill if response.raw_result.include?("#{skill}/SKILL.md")
        end
      end

      sorbet_coverage = mode_number == 3 ? measure_sorbet_coverage(env, workdir) : nil

      download_dir_artifacts(env, SNAP_DIR, "verify", extra_artifacts) if [3, 4].include?(mode_number)
      download_dir_artifacts(env, HOOK_DIR, "hooks", extra_artifacts) if mode_number == 5

      extra_artifacts["mode_meta.json"] = JSON.pretty_generate(
        mode_number: mode_number,
        mode_name: name,
        task: task.name,
        stratum: stratum[:slug],
        installed_skills: (mode_number == 2 ? stratum[:skills] : []),
        skills_read: skills_read,
        tampered_files: tampered,
        sorbet_coverage: sorbet_coverage
      )
    ensure
      cleanup_workspace!(env, workdir)
    end

    def cleanup_workspace!(env, workdir)
      w = Shellwords.escape(workdir)
      env.exec(<<~SH)
        set -eu
        rm -f #{w}/AGENTS.md #{w}/bin/verify #{w}/.agents/hooks.json
        rm -rf #{w}/.agent/skills #{w}/sorbet
        rmdir #{w}/.agent #{w}/.agents 2>/dev/null || true
        for rel in AGENTS.md saas/AGENTS.md; do
          if [ -f "#{BACKUP_DIR}/$rel" ]; then
            cp -p "#{BACKUP_DIR}/$rel" #{w}/"$rel"
          fi
        done
        rm -rf #{BACKUP_DIR} #{SNAP_DIR} #{HOOK_DIR}
      SH
    end

    def measure_sorbet_coverage(env, workdir)
      out = env.exec("cd #{Shellwords.escape(workdir)} && git status --porcelain -uall").output.to_s
      rb_files = out.lines.filter_map do |line|
        path = line[3..]&.strip
        next unless path&.end_with?(".rb") && !path.start_with?("sorbet/")

        path
      end.uniq

      typed_true = rb_files.count do |rel|
        head = env.exec("head -n 5 #{Shellwords.escape("#{workdir}/#{rel}")} 2>/dev/null").output.to_s
        head.match?(/#\s*typed:\s*(?:true|strict|strong)\b/)
      end

      { changed_rb_files: rb_files.size, typed_true_or_above: typed_true }
    rescue StandardError
      nil
    end

    def capture_working_diff(env, workdir)
      w = Shellwords.escape(workdir)
      idx = "/tmp/critic-diff.idx"
      cmd = "cd #{w} && GIT_INDEX_FILE=#{idx} git read-tree HEAD && GIT_INDEX_FILE=#{idx} git add -A && GIT_INDEX_FILE=#{idx} git diff --cached HEAD; rm -f #{idx}"
      env.exec(cmd).output.to_s
    end

    def download_dir_artifacts(env, remote_dir, prefix, extra_artifacts)
      res = env.exec("if [ -d #{remote_dir} ]; then find #{remote_dir} -type f -printf '%P\\n'; fi")
      return unless res.success?

      res.output.lines(chomp: true).reject(&:empty?).each do |rel|
        Tempfile.create("mode-art") do |tmp|
          env.download("#{remote_dir}/#{rel}", tmp.path)
          extra_artifacts["#{prefix}/#{rel}"] = File.binread(tmp.path)
        end
      end
    rescue StandardError
      nil
    end

    def upload_and_track(env, local_path, remote_path, hashes)
      env.upload(local_path, remote_path)
      hashes[remote_path] = Digest::SHA256.file(local_path).hexdigest
    end

    def write_remote_file(env, remote_path, content)
      Tempfile.create("mode-file") do |tmp|
        tmp.binmode
        tmp.write(content)
        tmp.flush
        env.upload(tmp.path, remote_path)
      end
    end

    def record_remote_hash(env, remote_path, hashes)
      sha = remote_sha256(env, remote_path)
      hashes[remote_path] = sha if sha
    end

    def remote_sha256(env, remote_path)
      res = env.exec("if [ -f #{Shellwords.escape(remote_path)} ]; then sha256sum #{Shellwords.escape(remote_path)} | awk '{print $1}'; fi")
      sha = res.output.to_s.strip
      sha.empty? ? nil : sha
    end
  end

  {
    1 => "mode1-baseline",
    2 => "mode2-skills",
    3 => "mode3-sorbet",
    4 => "mode4-batch",
    5 => "mode5-hooks",
    6 => "mode6-critic"
  }.each do |num, slug|
    klass = Class.new(BaseAgent) do
      const_set(:MODE_NUMBER, num)
      const_set(:NAME, slug)
    end
    const_set("Mode#{num}Agent", klass)
    Lemans::Agents.register(slug, klass)
  end
end
