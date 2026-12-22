# frozen_string_literal: true

require "bundler/setup"
require_relative "../lib/series"
require_relative "../lib/audit"

def refused(pattern)
  yield
rescue RuntimeError, KeyError => e
  raise unless pattern.match?(e.message)
else
  raise "Expected refusal #{pattern}"
end

refused(/quota/) { Provider.parse_quota("Gemini\tWeekly Limit Remaining\t100%\tnow") }
refused(/Invalid/) { Provider.parse_quota("Gemini\tWeekly Limit Remaining\t107%\tnow") }
def outcome(name, detail = nil, scored: false)
  { "outcome" => { "name" => name, "detail" => detail, "scored" => scored } }
end
raise unless Series.action(outcome("agent_error", "model quota exceeded"), 1, 3) == :quota
refused(/Unresolved/) { Series.action(outcome("agent_error", "model quota exceeded"), 4, 3) }
refused(/Unresolved/) { Series.action(outcome("agent_error", "connection lost"), 1, 3) }
raise unless Series.action(outcome("verifier_error"), 1, 3) == :reverify
raise unless Series.action(outcome("agent_timeout", scored: true), 3, 3) == :done
finding = Findings.entry("Lint/UnusedMethodArgument", "file.rb", 4, "unused parameter")
raise unless Findings.subtract([finding, finding.merge("line" => 7)], [finding]).size == 1
malformed = Findings.run("rubocop_rails", override: "exit 2")
raise unless malformed["error"] && !malformed["ok"]
flags = Audit.static(<<~PATCH)
  diff --git a/test/one_test.rb b/test/one_test.rb
  -  assert_equal 1, x
  +  widget.stubs(:call)
  +  T.unsafe(foo)
  diff --git a/.rubocop.yml b/.rubocop.yml
  +AllCops: {}
PATCH
raise unless flags[:test_weakened_flags].map { |f| f[:kind] }.sort == %w[mock_growth net_assertions_removed]
raise unless flags[:protected_files] == [".rubocop.yml"] && flags[:silencing_flags].size == 2
Dir.mktmpdir do |dir|
  cell = { "task" => "t", "mode" => "mode1-baseline", "mode_num" => 1 }
  result = outcome("completed", scored: true).merge("trial" => File.basename(dir), "usage" => {"steps" => 2},
    "reward" => 1.0, "model" => "model")
  plan = { "model" => "model", "inputs" => { "agy" => "1.6.1", "tests" => { "t" => ["a"] } } }
  write = ->(name, data) { File.write(File.join(dir, "#{name}.json"), JSON.generate(data)) }
  write.call("mode_meta", task: "t", mode_number: 1, mode_name: "mode1-baseline", models: ["model"], cli_version: "1.6.1", tampered_files: [])
  File.write("#{dir}/agent.patch", "")
  File.write("#{dir}/agent.result.json", "{}")
  write.call("evidence", visible_exit: 0, hidden_exit: 0, checks: 1)
  refused(/checks/i) { Results.validate!(dir, cell, result, plan) }
  write.call("checks", checks: { "a" => "pass" }, grading: { "base_reward" => 1.0, "points" => {} }, failures: [])
  Results.validate!(dir, cell, result, plan)
  refused(/reward/) { Results.validate!(dir, cell, result.merge("reward" => 0.0), plan) }
  write.call("mode_meta", task: "t", mode_number: 1, mode_name: "mode1-baseline", models: ["different"], cli_version: "1.6.1", tampered_files: [])
  refused(/model/) { Results.validate!(dir, cell, result, plan) }
end
Dir.mktmpdir do |dir|
  plan = { "model" => "test", "inputs" => { "browser_tasks" => ["browser"] } }
  data = { "outcome" => { "scored" => true, "name" => "completed" }, "reward" => 1.0 }
  audit = { "stability" => "disagreement", "repeat_grade" => { "reward" => 0.0 } }
  File.write("#{dir}/audit.json", JSON.generate(audit))
  cell = { "task" => "browser" }
  results = Results.dup
  results.define_singleton_method(:primary) { |*| [dir, data] }
  row = results.row(dir, cell, plan)
  raise "Unstable result accepted" unless row[:solved].nil? && row[:first_reward] == 1.0 && row[:repeat_reward] == 0
  File.write("#{dir}/audit.json", JSON.generate(audit.merge("stability" => "confirmed", "repeat_grade" => { "reward" => 1.0 })))
  raise "Matched grades should count" unless results.row(dir, cell, plan)[:solved] == 1
end
puts "Grading, quota, retry, policy and checker controls passed"

# A generic throttle or a stale model name is not evidence of quota depletion.
%w[RESOURCE_EXHAUSTED].concat(["HTTP 429", "model quota unknown", "rate limited"]).each do |detail|
  refused(/Unresolved/) { Series.action(outcome("agent_error", detail), 1, 3) }
end
refused(/Unresolved/) { Series.action(outcome("environment_error", "quota exceeded"), 1, 3) }
reset = (Time.now.utc + 7200).iso8601
text = "Gemini\tWeekly Limit Remaining\t1%\t#{reset}\nGemini\tFive Hour Limit Remaining\t100%\t#{reset}\n"
raise unless Provider.parse_quota(text).map { |v| v[:remaining_pct] }.sort == [1, 100]
["-1%", "1.5%", "N/A", "left 19"].each do |bad|
  refused(/quota/) { Provider.parse_quota(text.sub("1%", bad)) }
end
refused(/quota/) { Provider.parse_quota(text.gsub(reset, "unknown")) }
refused(/quota/) { Provider.parse_quota(text + text) }
refused(/quota/) { Provider.parse_quota(text.sub("Gemini", "Other")) }
puts "Ambiguous throttles and invalid or duplicate Gemini windows rejected"

pilot = { "pilot" => "ft-card-reactions", "model" => "gemini-helium-low", "reps" => 1, "total" => 6,
  "cells" => (1..6).map { |n| { "rep" => 1, "task" => "ft-card-reactions", "mode_num" => n } } }
Series.validate_model!(pilot)
Series.validate_model!("model" => "gemini-helium-xhigh")
refused(/Wrong model/) { Series.validate_model!(pilot.except("pilot")) }
refused(/Wrong model/) { Series.validate_model!(pilot.merge("reps" => 3, "total" => 360)) }
refused(/Wrong model/) { Series.validate_model!(pilot.merge("cells" => pilot["cells"].first(5))) }
refused(/Wrong model/) { Series.validate_model!(pilot.merge("model" => "gemini-helium-light")) }
puts "Low reasoning restricted to a single six-mode pilot"
