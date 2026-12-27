# frozen_string_literal: true

require "bundler/setup"
require_relative "../lib/replay"

STDOUT.sync = true
config = Lemans::Config.load_file(ENV.fetch("BENCH", "work/high-02/bench-ready"))
tasks = config.tasks.to_h { |t| [t.name, t] }
task = tasks.fetch("ft-account-id-rollout")
legacy = Replay.grade(task, task.dir.join("solution.patch").binread, legacy: true)
raise "Legacy state #{legacy[:status]} #{legacy[:error]}" unless legacy[:status] == "pass" && legacy[:checks].size == 3
puts "Legacy data, rollback and reapplication OK"

task = tasks.fetch("ft-saas-billing")
CheckEnvironment.offline(task) do |env|
  CheckEnvironment.install(env, task)
  checks = CheckEnvironment.run(env, Replay::CHECKERS)
  raise "Billing overlay failure" unless checks.all? { |c| c["ok"] }
  CheckEnvironment.types(env)
  env.exec!(%q{printf '# typed: true\nclass SaasProbe; def f; 1 + "bad"; end; end\n' >saas/app/models/saas_probe.rb})
  response = CheckEnvironment.run(env, ["sorbet"]).first
  raise "Billing probe missed" unless response["findings"].any? { |f| f["rule"] == "7002" && f["path"].end_with?("saas/app/models/saas_probe.rb") }
  puts "Billing clean baseline and SaaS type error 7002 OK"
end

task = tasks.fetch("ft-card-reactions")
bad = Replay.visible(task, "invalid diff")
raise "Malformed patch accepted" unless bad[:status] == "unknown"
puts "Failed snapshot application remains unknown"
