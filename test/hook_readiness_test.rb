# frozen_string_literal: true

require_relative "../lib/hook_readiness"

ROOT_ID = "solver"
TOOL = "rubocop_rails"
VERSION = "a" * 64
INPUT = "b" * 64
TIME = "2026-12-28T00:00:01Z"
TICKET = { "diag_id" => "example", "snapshot_id" => "example", "version" => VERSION, "phase" => "hook",
  "input_versions" => { TOOL => INPUT }, "selected" => [TOOL], "paths" => ["test/x.rb"], "deferred" => [],
  "timestamp" => TIME, "root" => ROOT_ID, "author" => "child", "database" => { "ready" => true } }
PLAN = TICKET.merge("event" => "hook_planned")
START = TICKET.merge("event" => "hook_started", "checker" => TOOL, "input_version" => INPUT)
CHECK = { "checker" => TOOL, "inputs_unchanged" => true, "observed" => INPUT, "scope" => ["test/x.rb"],
  "ok" => true, "findings" => [] }
CLEAN = TICKET.merge("event" => "hook_clean", "unchanged_during_check" => true, "checkers" => [CHECK])
REPORT = CLEAN.merge("event" => "diagnostic_generated", "checkers" => [CHECK.merge("ok" => false,
  "findings" => (1..2).map { |n| { "rule" => "R", "message" => "item #{n}" } })])
TURN = { "event" => "hook_invocation", "author" => "child", "root" => ROOT_ID, "invocation" => 4 }
SENT = TICKET.merge("event" => "diagnostic_sent", "recipient" => "child", "invocation" => 4,
  "observed" => { TOOL => INPUT }, "tools" => [TOOL], "route" => "author")
SKIP = SENT.merge("event" => "diagnostic_skipped", "reason" => "stale", "observed" => { TOOL => VERSION })
CLOSE = { "event" => "hook_handoff" }
TEXT = Feedback.pages(REPORT).join("\n")

def probe(events, execution, delivery = "NOT EXERCISED", text: TEXT, receiver: "child")
  events = [*events, CLOSE]
  message = { "type" => "SYSTEM_MESSAGE", "content" => text, "status" => "DONE" }
  record = { "conversation_id" => ROOT_ID, "transcript" => [], "subagents" => { "child" => { "transcript" => [] } } }
  Delivery.sessions(record).fetch(receiver)["transcript"] << message if text
  items = Delivery.trace(record, events.select { |r| r["checkers"] }, hooks: events)
  state = HookReadiness.evaluate(events, items, root: ROOT_ID, first_at: "2026-12-28T00:00:03Z")
  raise state.inspect unless state.values_at(:execution, :delivery) == [execution, delivery]
end

probe([PLAN, START, CLEAN], "PASS")
empty = PLAN.merge("selected" => [], "input_versions" => {})
probe([empty.merge("paths" => ["docs/a.md"])], "NOT EXERCISED")
probe([empty], "FAIL")
probe([PLAN, CLEAN], "FAIL")
probe([PLAN, START], "FAIL")
probe([PLAN, START, START, CLEAN], "FAIL")
probe([PLAN, START.merge("input_version" => VERSION), CLEAN], "FAIL")
probe([PLAN, START, CLEAN.merge("version" => INPUT)], "FAIL")
probe([PLAN, START, CLEAN.merge("timestamp" => "2026-12-28T00:00:04Z")], "FAIL")
probe([PLAN, START, CLEAN.merge("event" => "hook_timeout")], "FAIL")
probe([PLAN, START, CLEAN.merge("checkers" => [CHECK.merge("skipped" => "hook_deadline")])], "FAIL")
probe([CLOSE, PLAN, START, CLEAN], "NOT EXERCISED")
probe([PLAN.merge("event" => "hook_missed")], "FAIL")
chain = [PLAN, START, REPORT]
probe(chain, "PASS", "FAIL")
probe([*chain, TURN, SENT], "PASS", "PASS")
probe([*chain, TURN, SENT], "PASS", "FAIL", text: TEXT.lines[0...-1].join)
probe([*chain, TURN, SENT], "PASS", "FAIL", receiver: ROOT_ID)
probe([*chain, TURN, SENT.merge("recipient" => ROOT_ID)], "PASS", "FAIL", receiver: ROOT_ID)
probe([*chain, TURN, SENT, SENT], "PASS", "FAIL")
probe([*chain, TURN, SENT.merge("tools" => ["brakeman"])], "PASS", "FAIL")
probe([*chain, TURN, SKIP], "PASS", text: nil)
probe([*chain, TURN, SKIP.merge("observed" => { TOOL => INPUT })], "PASS", "FAIL", text: nil)
no_turn = SKIP.merge("reason" => "no_next_invocation").except("observed", "invocation", "recipient")
probe([*chain, no_turn], "PASS", text: nil)
probe([*chain, TURN, no_turn], "PASS", "FAIL", text: nil)
probe([*chain, TURN, SKIP.merge("reason" => "lost")], "PASS", "FAIL", text: nil)

db = "database_consistency"
pending = PLAN.merge("paths" => ["db/schema.rb"], "database" => { "ready" => false }, "deferred" => [db],
  "selected" => %w[archspec brakeman], "input_versions" => { "archspec" => VERSION, "brakeman" => VERSION })
starts = pending["selected"].map { |tool| START.merge("checker" => tool, "input_version" => VERSION) }
results = pending["selected"].map { |tool| CHECK.merge("checker" => tool, "scope" => "project", "observed" => VERSION) }
early = [pending, *starts, pending.merge("checkers" => results, "event" => "hook_clean", "unchanged_during_check" => true)]
resume = PLAN.merge("paths" => [], "diag_id" => "db", "snapshot_id" => "db", "selected" => [db], "input_versions" => { db => VERSION })
probe(early, "PASS")
probe([*early, resume], "FAIL")
probe([*early, resume.merge("selected" => [], "input_versions" => {})], "FAIL")
probe([*early, resume, START.merge("checker" => db, "diag_id" => "db", "input_version" => VERSION),
  resume.merge("event" => "hook_clean", "unchanged_during_check" => true,
               "checkers" => [CHECK.merge("checker" => db, "observed" => VERSION, "scope" => "project")])], "PASS")
puts "Early plan, version, completion, deferred database, justified skips and recipient-specific delivery verified"
