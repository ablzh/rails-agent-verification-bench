# frozen_string_literal: true

require_relative "../lib/delivery"
require "tmpdir"
require "fileutils"

items = (1..11).map { |n| { "rule" => "7003", "path" => "app/service.rb", "line" => n, "message" => "Missing method ☃ " + "z" * 900 } }
report = { "snapshot_id" => "verify-01", "checkers" => [{ "checker" => "sorbet", "findings" => items, "ok" => false }] }
parts = Feedback.pages(report)
raise unless parts.size > 1 && parts.join.include?("service.rb:11")
full = parts.join("\n")
source = ->(type, content, step = 1) { { "type" => type, "status" => "DONE", "content" => content, "step_index" => step } }
history = [source.call("USER_INPUT", full), source.call("PLANNER_RESPONSE", full),
           source.call("GENERIC", full.lines.grep(/^\[verify-01\/\d+\]/).take(6).join, 2)]
raw = { "conversation_id" => "root", "transcript" => history }
delivery = -> { Delivery.trace(raw, [report]) }
raise "Truncation not detected" unless delivery.call.count { |f| f["receipts"].any? } == 6
history << source.call("SYSTEM_MESSAGE", full.gsub("\n", "\r\n"), 3)
raise unless delivery.call.size == 11 && delivery.call.all? { |f| f["receipts"].one? }
raw["subagents"] = { "child" => { "transcript" => [source.call("GENERIC", full)] } }
raise unless delivery.call.all? { |f| f["receipts"].map { |r| r["session"] }.sort == %w[child root] }
history.replace([source.call("GENERIC", "[Verification verify-01]")])
raise unless delivery.call.all? { |f| f["receipts"].map { |r| r["session"] } == ["child"] }
report["phase"] = "hook"
report["author"] = "other"
sent = [{ "event" => "diagnostic_sent", "diag_id" => "verify-01", "recipient" => "child" }]
history << source.call("SYSTEM_MESSAGE", full)
raise if Delivery.trace(raw, [report]).any? { |f| f["receipts"].any? }
matches = Delivery.trace(raw, [report], hooks: sent)
raise unless matches.first["intended"] == ["child"] && matches.first["other_observations"].map { |r| r["session"] } == ["root"]
raise unless matches.first["receipts"].first["later_model_turn"] == false
raise unless matches.size == 11 && matches.all? { |row| row["receipts"].map { |r| r["session"] } == ["child"] }
report["phase"] = "first"
history.replace([source.call("USER_INPUT", full), source.call("PLANNER_RESPONSE", full)])
raise if Delivery.trace(raw, [report], revision_start: 2).any? { |f| f["receipts"].any? }
history << source.call("USER_INPUT", "<USER_REQUEST>\n#{full}\n</USER_REQUEST>")
raise unless Delivery.trace(raw, [report], revision_start: 2).all? { |f| f["receipts"].one? }
raise unless Delivery.received?(history, 2, full) && !Delivery.received?(history, 2, full + " ")
raise if Delivery.received?(history, 3, full)
puts "Each diagnostic requires complete content in the correct channel and phase"

Dir.mktmpdir do |dir|
  %w[one two].each do |guide|
    FileUtils.mkdir_p("#{dir}/.agent/skills/#{guide}")
    File.write("#{dir}/.agent/skills/#{guide}/SKILL.md", "name: #{guide}\n")
  end
  call = ->(guide) { { "name" => "read_file", "args" => { "Path" => ".agent/skills/#{guide}/SKILL.md" } } }
  reads = -> { Delivery.skills(raw, %w[one two], dir) }
  raise unless reads.call.empty?
  raw["transcript"] = [{ "type" => "PLANNER_RESPONSE", "tool_calls" => [call["one"], call["two"]] },
                       source.call("GENERIC", "Showing lines 1-1 of 1\nname: one"),
                       source.call("GENERIC", "Could not open file")]
  raise unless reads.call.map { |r| r["skill"] } == ["one"]
  raw["subagents"]["child"]["transcript"] = [{ "type" => "PLANNER_RESPONSE", "tool_calls" => [call["two"]] },
    source.call("GENERIC", "Showing lines 1-1 of 1\nname: two")]
  raise unless reads.call.map { |r| r.values_at("session", "skill") } == [%w[root one], %w[child two]]
end
puts "Installed guides, failed reads and child reads are distinct"
