# frozen_string_literal: true

require "bundler/setup"
require "tmpdir"
require_relative "../lib/audit"

def Replay.checks(*) = { status: "unknown" }
def Replay.grade(*)
  @calls = @calls.to_i + 1
  raise "Unexpected repeat" if @calls > 1
  { status: "measured", visible_exit: 1, reward: 0.0, checks: nil }
end

Dir.mktmpdir do |dir|
  task = Struct.new(:name, :digest, :config, :dir).new("t", "d", Struct.new(:digest).new("p"), Pathname(dir))
  File.write("#{dir}/verification_test.rb", "application_system_test_case")
  File.write("#{dir}/agent.patch", "synthetic")
  File.write("#{dir}/evidence.json", JSON.generate(visible_exit: 0))
  File.write("#{dir}/result.json", JSON.generate(trial: "id", task: "t", task_digest: "d", profile_digest: "p", reward: 1.0))
  Dir.mkdir("#{dir}/hooks")
  events = "#{dir}/hooks/events.jsonl"
  File.write(events, "invalid")
  begin
    Audit.new(dir, task:).run
    raise "Expected failure after repeat"
  rescue JSON::ParserError
    File.write(events, "")
  end
  info = Audit.new(dir, task:).run
  raise unless info[:stability] == "disagreement" && info.dig(:repeat_grade, :reward) == 0.0
  raise unless Results.read("#{dir}/result.json")["reward"] == 1.0
  File.write("#{dir}/agent.patch", "different")
  begin
    Audit.new(dir, task:).run
    raise "Reused stale evidence"
  rescue RuntimeError => e
    raise unless e.message.include?("Stale")
  end
end
puts "Browser disagreement and both observations survived a later audit failure"
