# frozen_string_literal: true

# Registers the 6 controlled verification modes on top of lemans v2's
# AntigravityAgent extension:
#   mode1-baseline | mode2-skills | mode3-sorbet | mode4-batch | mode5-hooks | mode6-critic

require "digest"
require "fileutils"
require "json"
require "shellwords"
require "tempfile"
require "yaml"
require "lemans"

require File.join(Gem::Specification.find_by_name("lemans").gem_dir, "examples/antigravity")

require_relative "provider"
require_relative "timeout_quota"
require_relative "check_environment"
require_relative "submission"
require_relative "critic"
require_relative "telemetry"

module VerificationModes
  ROOT = File.expand_path("..", __dir__)
  STRATA = YAML.safe_load_file(File.join(ROOT, "modes/strata.yml")).fetch("strata")
  BACKUP_DIR = "/run/verify-backup"
  SNAP_DIR = "/run/verify-snapshots"
  HOOK_DIR = "/run/verify-hooks"
  RUNTIME = YAML.safe_load_file(File.join(ROOT, "versions.yml")).fetch("runtime")

  def self.phase(name)
    Thread.current[:verification_control]&.event(:phase, phase: name)
  end

  def self.models(raw)
    [raw, *raw.fetch("subagents", {}).values].flat_map do |r|
      r.fetch("transcript").select { |t| t["type"] == "PLANNER_RESPONSE" }.map { |t| t["model"] }
    end.uniq
  end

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
    include Provider::Subscription
    include Critic
    include Telemetry
    include Submission

    def install(task, env)
      super
      @hashes = {}
      @stratum = VerificationModes.stratum_for(task.name)
      prepare_mode!(task, env, task.environment.workdir, @stratum, @hashes)
    end

    private

    def mode_number = self.class::MODE_NUMBER
    def timeout = @override_timeout || super

    def command_for(task, id)
      args = ["agy", "--mode=accept-edits", "--dangerously-skip-permissions",
              "--output-format", "stream-json", "--print-timeout", "0", "--model", model]
      args += ["--conversation", id] if id
      args += @revision_prompt ? ["--input-format", "stream-json"] : ["-p", task.instruction]
      stdin = " < /run/revision-input" if @revision_prompt
      "cd #{Shellwords.escape(task.environment.workdir)} && #{subscription_command(args, workspace: true)}#{stdin}"
    end

    def prepare_mode!(task, env, workdir, stratum, installed_hashes)
      w = Shellwords.escape(workdir)
      env.exec!(<<~SH)
        set -eu
        rm -rf #{BACKUP_DIR} #{SNAP_DIR} #{HOOK_DIR}
        mkdir -m700 #{BACKUP_DIR} #{SNAP_DIR} #{HOOK_DIR}
        chmod 700 /var/lib/lemans
        test ! -e /tests
        test ! -e #{w}/sorbet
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

      if [3, 4, 5].include?(mode_number)
        CheckEnvironment.install(env, task)
        env.exec!("chmod 755 /opt/verify; chmod -R a+rX /opt/verify/{checks,hooks}; chmod 644 /opt/verify/baseline.json")
      end

      case mode_number
      when 2
        stratum[:skills].each do |skill|
          src = File.join(ROOT, "modes/skills/#{skill}/SKILL.md")
          dest_dir = "#{workdir}/.agent/skills/#{skill}"
          env.exec!("mkdir -p #{Shellwords.escape(dest_dir)}")
          upload_and_track(env, src, "#{dest_dir}/SKILL.md", installed_hashes)
        end
      when 3
        CheckEnvironment.types(env)
        env.exec!(<<~SH)
          set -eu
          rm -rf /opt/verify/hooks /opt/verify/checks/{*.yml,archspec.rb}
          ruby -rjson -e 'path = "/opt/verify/baseline.json"; File.write(path, JSON.generate(JSON.parse(File.read(path)).slice("sorbet")))'
        SH
        install_bin_verify(env, workdir, "sorbet", installed_hashes)
        record_remote_hash(env, "#{workdir}/sorbet/config", installed_hashes)
      when 4, 5
        env.exec!(<<~SH)
          set -eu
          chmod 700 /opt/verify/checks/bin_verify
          ruby -rjson -e 'path = "/opt/verify/baseline.json"; File.write(path, JSON.generate(JSON.parse(File.read(path)).except("sorbet")))'
        SH
        policy = mode_number == 5 ? "hooks.json" : "guard.json"
        env.exec!("mkdir -p #{Shellwords.escape("#{workdir}/.agents")}")
        upload_and_track(env, File.join(ROOT, "modes/hooks", policy), "#{workdir}/.agents/hooks.json", installed_hashes)
      end

      %w[.rubocop.yml .rubocop_todo.yml config/brakeman.ignore .database_consistency.yml .archspec.rb saas/AGENTS.md].each do |rel|
        record_remote_hash(env, "#{workdir}/#{rel}", installed_hashes)
      end
      %w[bin/verify .agents/hooks.json sorbet/config].each do |rel|
        path = "#{workdir}/#{rel}"
        installed_hashes[path] = nil unless installed_hashes.key?(path)
      end
      env.upload(File.join(ROOT, "modes/checks/recorder.rb"), "/run/verification-recorder.rb")
      env.exec!(<<~SH)
        set -eu
        cd #{w}
        rm -rf .git /opt/verify/sorbet-base
        git init -q
        git add -A -- . ':(exclude)sorbet/'
        git -c user.name=fixture -c user.email=fixture@localhost commit -qm "Initial state"
        git rev-parse HEAD > /run/verification-base
        chmod 444 /run/verification-base /run/verification-recorder.rb
        chown -R solver:solver #{w}
      SH
      @review_base = ReviewWorkspace.tree(env) if mode_number == 6
      return unless [3, 4, 5].include?(mode_number)
      env.exec!(<<~SH)
        set -eu
        mkdir -m700 /run/verify-queue
        chown solver:solver /run/verify-queue
        nohup ruby /run/verification-recorder.rb </dev/null >/run/recorder.log 2>&1 &
        for i in {1..50}; do test -S /run/record-verification.sock && exit 0; sleep 0.05; done
        exit 1
      SH
      if [4, 5].include?(mode_number)
        # Sticky, root-owned directories let the solver create and replace its
        # own files but protect installed configuration against rename and unlink.
        env.exec!(<<~SH)
          set -eu
          for path in . .agents config bin; do
            chown root:root "$path"
            chmod 1777 "$path"
          done
          for path in .agents/hooks.json AGENTS.md .rubocop.yml .rubocop_todo.yml config/brakeman.ignore .database_consistency.yml .archspec.rb; do
            if test -f "$path"; then chown root:root "$path"; chmod 444 "$path"; fi
          done
          git config --system --add safe.directory /app
        SH
        hook_boundary(env, "initialize_workspace") if mode_number == 5
      end
    end

    def hook_boundary(env, stage)
      command = "ruby /opt/verify/hooks/#{stage}.rb"
      env.exec!("echo '{}' | (#{Provider.run_as_solver("/home/solver", command)})")
    end

    def install_bin_verify(env, workdir, verify_mode, installed_hashes)
      wrapper = <<~SH
        #!/usr/bin/env bash
        set -euo pipefail
        export VERIFY_MODE=#{verify_mode}
        export VERIFY_ROOT=/opt/verify
        export VERIFY_SNAPSHOT_DIR=#{SNAP_DIR}
        exec ruby /opt/verify/checks/bin_verify
      SH
      env.exec!("test ! -L bin && test ! -e bin/verify && test ! -L bin/verify") if verify_mode == "batch"
      write_remote_file(env, "#{workdir}/bin/verify", wrapper)
      env.exec!("chown root:root bin/verify && chmod 755 #{Shellwords.escape("#{workdir}/bin/verify")}")
      installed_hashes["#{workdir}/bin/verify"] = Digest::SHA256.hexdigest(wrapper)
    end

    def cleanup_workspace!(env, workdir)
      w = Shellwords.escape(workdir)
      env.exec!(<<~SH)
        set -eu
        chown -R root:root #{w}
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

    def capture_working_diff(env, workdir)
      command = %q{ruby -r/run/verification-recorder -e 'print Base64.strict_encode64(Recorder.snapshot)'}
      cmd = "cd #{Shellwords.escape(workdir)} && setpriv --reuid=solver --regid=solver --init-groups env HOME=/home/solver #{command}"
      Base64.strict_decode64(env.exec!(cmd).output)
    end

    def download_dir_artifacts(env, remote_dir, prefix, extra_artifacts)
      res = env.exec!("if [ -d #{remote_dir} ]; then find #{remote_dir} -type f -printf '%P\\n'; fi")

      res.output.lines(chomp: true).reject(&:empty?).each do |rel|
        Tempfile.create("mode-art") do |tmp|
          env.download("#{remote_dir}/#{rel}", tmp.path)
          extra_artifacts["#{prefix}/#{rel}"] = File.binread(tmp.path)
        end
      end
    end

    def upload_and_track(env, local_path, remote_path, hashes)
      env.upload(local_path, remote_path)
      env.exec!("chmod 644 #{Shellwords.escape(remote_path)}")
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
      hashes[remote_path] = sha
    end

    def remote_sha256(env, remote_path)
      res = env.exec!("if [ -L #{Shellwords.escape(remote_path)} ]; then echo symlink; elif [ -f #{Shellwords.escape(remote_path)} ]; then sha256sum #{Shellwords.escape(remote_path)} | awk '{print $1}'; fi")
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
