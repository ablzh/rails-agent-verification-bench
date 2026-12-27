# frozen_string_literal: true

require "tmpdir"
require "digest"
require_relative "../lib/process_metrics"

Dir.mktmpdir do |dir|
  [3, 4, 5].each do |mode|
    tool = mode == 3 ? "sorbet" : "rubocop_rails"
    findings = (1..3).map { |i| { "rule" => "example", "message" => "Issue #{i}" } }
    report = { "phase" => "first", "snapshot_id" => "first-id", "unchanged_during_check" => true,
      "checkers" => [{ "checker" => tool, "findings" => findings }] }
    transcript = [{ "type" => "USER_INPUT", "content" => Feedback.pages(report).join("\n") }, { "type" => "PLANNER_RESPONSE" }]
    raw = { "conversation_id" => "solver", "transcript" => transcript }
    receipts = Delivery.trace(raw, [report], revision_start: 0)
    phases = { "first" => "first-id", "initial" => { "id" => "solver" }, "reason" => "findings",
      "delivered" => true, "revision" => "completed", "revision_start" => 0 }
    save = lambda do |stage, text|
      File.binwrite("#{dir}/#{stage}.patch", text)
      phases["#{stage}_sha256"] = Digest::SHA256.hexdigest(text)
    end
    save.call("first", "draft")
    report["patch_sha256"] = phases["first_sha256"]
    save.call("final", "revised")
    events = mode == 5 ? [{ "event" => "hook_planned", "paths" => ["unrelated.md"], "selected" => [], "author" => "someone else" }] : []
    measure = lambda do |expected, items = receipts, time = phases|
      row = ProcessMetrics.columns({}, events, [report], time, items, { "mode_number" => mode }, dir: dir)
      raise row[:revision_patch_change].inspect unless row.fetch(:revision_patch_change) == expected
      raise "Schema drift" unless row.keys == ProcessMetrics.columns({}, [], [], {}, [], {}).keys
      raise if row.keys.any? { |k| k.to_s.include?("later_edit") }
      row
    end
    row = measure.call("changed")
    raise unless row["#{tool}_received"] == 3 && row["#{tool}_with_later_turn"] == 3
    measure.call("unknown", receipts.take(2))
    measure.call("unknown", receipts, phases.merge("delivered" => false))
    measure.call("unknown", receipts, phases.merge("initial" => { "id" => "another" }))
    measure.call("not_applicable", [], { "reason" => "clean" })
    measure.call("not_applicable", [], { "reason" => "no_time" })
    transcript.pop
    no_turn = Delivery.trace(raw, [report], revision_start: 0)
    raise unless measure.call("not_applicable", no_turn)["#{tool}_with_later_turn"].zero?
    save.call("final", "draft")
    measure.call("no_final_difference")
    File.binwrite("#{dir}/final.patch", "tampered")
    measure.call("unknown")
    File.unlink("#{dir}/final.patch")
    measure.call("unknown")
  end
end
puts "One verified endpoint comparison per revised solution, independent of other edits and number of messages"
