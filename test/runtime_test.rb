# frozen_string_literal: true

# Real Docker, no model and no network. An empty submission must remain empty.
require "bundler/setup"
ENV["LEMANS_ANTIGRAVITY_AUTH_FILE"] = File.expand_path(__FILE__) # credential-free test
require_relative "../lib/modes"

STDOUT.sync = true
config = Lemans::Config.load_file(ENV.fetch("BENCH", "work/high-02/bench-ready"))
task = config.tasks.find { |t| t.name == "ft-card-reactions" }
modes = ARGV.empty? ? (1..6).to_a : ARGV.map { |s| Integer(s) }

def run_solver(env, cmd)
  env.exec(Provider.run_as_solver("/home/solver", "bash -c #{Shellwords.escape(cmd)}"), timeout: 300)
end

def succeed(env, cmd)
  result = run_solver(env, cmd)
  raise "Unexpected exit #{result.exit_code}: #{result.output[0,600]}" unless result.success?
  result.output
end

def hook(env, name, data)
  cmd = "cd /tmp && printf %s #{Shellwords.escape(JSON.generate(data))} | ruby /opt/verify/hooks/#{name}.rb"
  JSON.parse(succeed(env, cmd))
end

modes.each do |n|
  CheckEnvironment.offline(task) do |env|
    agent = VerificationModes.const_get("Mode#{n}Agent").new(profile: config.agent, model: VerificationModes::RUNTIME.fetch("model"))
    patch = Lemans::Trial::Patch.new(task, env)
    patch.seal!
    agent.install(task, env)
    succeed(env, "test $(id -u) = 10001 && ! test -r /var/lib/lemans/git/HEAD && ! test -r /run/verify-hooks && test -r AGENTS.md && git status --porcelain >/dev/null")
    succeed(env, "test ! -r /opt/verify/Gemfile") if [1, 2, 6].include?(n)
    raise "Setup leaked into working patch" unless agent.send(:capture_working_diff, env, "/app").empty?
    puts "mode #{n} installation, isolation and initial diff OK"
    case n
    when 2
      succeed(env, "test -r .agent/skills/rails-safe-migrations/SKILL.md")
    when 3
      succeed(env, "! grep -E 'def reactions\\b' sorbet/rbi/dsl/card.rbi && bin/verify")
      succeed(env, %q{printf '# typed: true\nclass Probe; def f; 1 + "bad"; end; end\n' >app/models/probe.rb})
      failed = run_solver(env, "bin/verify")
      raise failed.output[0, 700] if failed.success? || !failed.output.include?("7002")
      coverage = agent.send(:measure_sorbet_coverage, env)
      raise coverage.inspect unless coverage["typed_true_or_above"] == 1
      succeed(env, "rm app/models/probe.rb")
      puts "Sorbet 7002, unseeded association absent, coverage OK"
    when 4
      succeed(env, "bin/verify")
      succeed(env, <<~SH)
        cat >app/models/probe.rb <<'RUBY'
        class Probe < ApplicationRecord
          def unused(param)
            ApplicationController.new
          end
        end
        RUBY
        cat >app/controllers/probes_controller.rb <<'RUBY'
        class ProbesController < ApplicationController
          def create
            eval(params[:expression])
          end
        end
        RUBY
      SH
      failed = run_solver(env, "bin/verify")
      event = JSON.parse(env.exec!("tail -1 /run/verify-snapshots/events.jsonl").output)
      puts event["checkers"].to_h { |r| [r["checker"], r["error"] || r["findings"].map { |f| f["rule"] }.uniq] }.inspect
      raise "Positive batch controls missed" unless !failed.success? && event["checkers"].size == 4 &&
        event["checkers"].all? { |r| !r["error"] && r["findings"].any? }
      succeed(env, "rm app/models/probe.rb app/controllers/probes_controller.rb")
    when 5
      # agy can invoke a hook outside /app even when its tool edits /app.
      %w[app/models/card.rb config/routes.rb].each do |rel|
        hook(env, "post_tool_use", stepIdx: 10, cwd: "/tmp", toolCall: { name: "edit_file", args: { Path: "/app/#{rel}" } })
        row = JSON.parse(env.exec!("tail -1 /run/verify-hooks/events.jsonl").output)
        raise "Unexpected existing offense on #{rel}: #{row["event"]}" unless row["event"] == "hook_clean"
      end
      denied = hook(env, "pre_tool_use", toolCall: { name: "write_file", args: { Path: "/app/AGENTS.md" } })
      raise "Hook did not block" unless denied["decision"] == "deny"
      cmd = %q{printf 'class Probe; def unused(param); 1; end; end\n' >app/models/probe.rb}
      payload = { stepIdx: 1, cwd: "/app", toolCall: { name: "run_command", args: { CommandLine: cmd } } }
      hook(env, "pre_tool_use", payload)
      succeed(env, cmd)
      hook(env, "post_tool_use", payload)
      injection = hook(env, "pre_invocation", invocationNum: 2)
      events = env.exec!("cat /run/verify-hooks/events.jsonl").output.lines.map { |line| JSON.parse(line) }
      generated = events.find { |r| r["event"] == "diagnostic_generated" }
      raise events.inspect unless generated && injection.to_s.include?(generated["diag_id"]) && generated.fetch("findings").all? { |f| f["evidence"] }
      succeed(env, "rm app/models/probe.rb")
      puts "shell edit, block, snapshot and diagnostic injection OK"
    when 6
      succeed(env, "echo proof >proof.rb && git add proof.rb && git -c user.email=x@y -c user.name=x commit -qm test")
      diff = agent.send(:capture_working_diff, env, "/app")
      raise "Invalid self-commit diff" unless diff.include?("+proof") && !diff.include?("AGENTS.md")
      succeed(env, "rm proof.rb")
    end
    if [3, 4, 5].include?(n)
      dir = n == 5 ? "/run/verify-hooks" : "/run/verify-snapshots"
      succeed(env, "! test -r #{dir}/events.jsonl && ! test -w /opt/verify/checks/findings.rb && ! test -w /opt/verify/baseline.json")
      artifacts = {}
      agent.send(:download_dir_artifacts, env, dir, "events", artifacts)
      raise "No snapshot stored" unless artifacts.keys.any? { |x| x.end_with?(".patch") }
    end
    agent.send(:cleanup_workspace!, env, "/app")
    cleaned = patch.collect!
    raise "Unexpected final diff #{cleaned.bytesize} bytes" unless cleaned.empty?
    puts "mode #{n} clean handoff OK"
  end
end
