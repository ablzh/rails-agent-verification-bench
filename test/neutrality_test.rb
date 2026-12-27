# frozen_string_literal: true

# Verify the baseline in an independent container, as the actual UID.
require "bundler/setup"
require_relative "../lib/replay"
require_relative "../lib/provider"

STDOUT.sync = true
config = Lemans::Config.load_file(ENV.fetch("BENCH", "work/high-02/bench-ready"))
expected = Replay::CHECKERS + ["sorbet"]
failures = []
tasks = config.tasks.select { |task| ARGV.empty? || ARGV.include?(task.name) }
abort "Unknown task" unless ARGV.empty? || ARGV.sort == tasks.map(&:name).sort
tasks.each do |task|
  CheckEnvironment.offline(task) do |env|
    CheckEnvironment.install(env, task)
    CheckEnvironment.types(env)
    env.exec!(<<~SH)
      set -eu
      chmod 755 /opt/verify
      chmod -R a+rX /opt/verify/checks
      chmod 644 /opt/verify/baseline.json
      rm -rf /opt/verify/sorbet-base
      chown -R solver:solver /app
    SH
    run = lambda do |names|
      script = "require '/opt/verify/checks/findings'; puts JSON.generate(#{names.inspect}.map { |n| Findings.run(n) })"
      command = Provider.run_as_solver("/home/solver", "ruby -e #{Shellwords.escape(script)}")
      JSON.parse(env.exec!(command, timeout: 240).output)
    end
    lock = env.exec!("sha256sum /opt/verify/Gemfile.lock").output
    rows = run.call(expected)
    raise "Verifier lock changed" unless lock == env.exec!("sha256sum /opt/verify/Gemfile.lock").output
    fresh = rows.to_h { |r| [r["checker"], r["error"] || r["findings"].size] }
    ok = fresh.keys.sort == expected.sort && rows.all? { |r| r["ok"] }
    failures << task.name unless ok
    puts "#{task.name} #{ok ? "PASS" : "FAIL"} #{fresh.inspect[0, 500]}"
    case task.name
    when "ft-webhook-delivery-trust-and-restart"
      base = JSON.parse(CheckEnvironment.baseline_path(task).read)
      raise "Missing fixture" unless base.fetch("sorbet").any?
      env.exec!(%q{printf '# typed: true\nclass AnotherProbe; def f; 1 + "bad"; end; end\n' >app/models/another_probe.rb})
      result = run.call(["sorbet"]).first
      raise "Regression masked" unless result.fetch("findings").map { |f| f["rule"] } == ["7002"]
      puts "Sorbet retained the new error while subtracting existing errors"
    when "ft-card-drop-settled-landing"
      entry = JSON.parse(CheckEnvironment.baseline_path(task).read)["rubocop_rails"].find { |f| f["rule"] == "Lint/UnusedMethodArgument" }
      raise "No unused-argument control available" unless entry
      path = Shellwords.escape(entry.fetch("path"))
      env.exec!(%Q{printf '\\nclass AdditionalProbe; def example(unused_argument); 1; end; end\\n' >> #{path}})
      result = run.call(["rubocop_rails"]).first
      raise "New offense in same file lost" unless result["findings"].any? { |f| f["rule"] == entry["rule"] && f["path"] == entry["path"] }
      puts "New offense in an existing rule and file detected"
    end
  end
end
abort "Baseline mismatch #{failures.inspect}" unless failures.empty?
puts "Independent clean-state controls passed on #{tasks.size} tasks"
