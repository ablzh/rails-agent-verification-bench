# frozen_string_literal: true

require "bundler/setup"
require "tmpdir"
require_relative "../lib/audit"

# Replace the offline Docker boundary. The rest of the audit reads a trial
# directory and produces the same evidence as the command.
def Replay.checks(*)
  { status: "measured", checkers: Replay::CHECKERS.map { |name| { "checker" => name, "findings" => [], "ok" => true } } }
end
def Replay.grade(_task, patch)
  raise "Regraded an unchanged submission" unless patch == "earlier"
  { status: "measured", reward: 0.0, visible_exit: 1, checks: nil }
end

def trial(name)
  Dir.mktmpdir do |dir|
    task = Struct.new(:name, :digest, :config, :dir).new(name, "d", Struct.new(:digest).new("p"), Pathname(dir))
    File.write("#{dir}/agent.patch", "synthetic")
    File.write("#{dir}/evidence.json", JSON.generate(visible_exit: 0))
    File.write("#{dir}/mode_meta.json", JSON.generate(tampered_files: []))
    File.write("#{dir}/result.json", JSON.generate(trial: "id", task: name, task_digest: "d", profile_digest: "p",
                                                   outcome: { scored: true }, reward: 1.0))
    yield dir, task
  end
end

trial("browser") do |dir, task|
  File.write("#{dir}/verification_test.rb", "application_system_test_case")
  info = Audit.new(dir, task:).run
  raise unless info[:status] == "measured" && info[:final][:checkers].size == 4
  raise if info.key?(:stability) || File.exist?("#{dir}/repeat_grade.json")
end

trial("ft-account-id-rollout") do |dir, task|
  File.write("#{dir}/verification_test.rb", "")
  checks = %w[live_database rollback_attempts rolled_back_and_reapplied].to_h { |n| [n, "pass"] }
  File.write("#{dir}/checks.json", JSON.generate(checks: checks.merge("another" => "pass")))
  info = Audit.new(dir, task:).run
  raise unless info.dig(:legacy, :checks) == checks && info[:status] == "measured"
  File.delete("#{dir}/checks.json")
  File.write("#{dir}/evidence.json", JSON.generate(visible_exit: 1))
  info = Audit.new(dir, task:).run
  raise unless info.dig(:legacy, :status) == "not_run" && info[:status] == "measured"
end
puts "Browser and rollout audits use the primary grade and preserve the common checks"

trial("critic") do |dir, task|
  File.write("#{dir}/checks.json", JSON.generate(checks: { "result" => "pass" }))
  write_review = lambda do |patch, verdict|
    File.write("#{dir}/critic_initial.patch", patch)
    File.write("#{dir}/critic.json", JSON.generate(patch_sha256: Digest::SHA256.hexdigest(patch), verdict: verdict))
  end
  %w[approved objections].each do |verdict|
    write_review.call("synthetic", verdict)
    info = Audit.new(dir, task:).run
    raise unless info[:critic_patch_changed] == false && info[:critic_initial_reward] == 1.0
    raise unless info.dig(:critic_initial, :checks) == { "result" => "pass" }
    raise unless info.dig(:critic_initial, :source) == "primary"
    raise if verdict == "objections" && info[:interventions].first[:classification] != "manual_review"
  end
  File.write("#{dir}/critic_initial.patch", "tampered")
  info = Audit.new(dir, task:).run
  raise "Corrupt critic patch accepted" unless info[:status] == "unknown" && info[:critic_initial_reward].nil?
  write_review.call("earlier", "objections")
  info = Audit.new(dir, task:).run
  raise unless info.values_at(:critic_patch_changed, :critic_initial_reward, :critic_final_reward) == [true, 0.0, 1.0]
end
puts "Critic comparison respects verified patch identity and keeps manual review independent"
