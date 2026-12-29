# frozen_string_literal: true

require_relative "support/agy_fixture"
require "pathname"

def simulate(remaining:, stall: :initial, diagnostics: [], mode: 1, reset_in: 1800, no_init: false, failure: false)
  profile = Struct.new(:timeout, :step_limit, :exec_timeout, :max_output_tokens, :cost_limit).new(5400)
  env = Thread.current[:env] = InMemoryRunner.new(600)
  Thread.current[:remaining], Thread.current[:stall] = remaining, stall
  Thread.current[:diagnostics], Thread.current[:probes] = diagnostics, 0
  Thread.current[:no_init] = no_init
  Thread.current[:failure_lines] = failure ? diagnostics : nil
  Thread.current[:reply] = failure ? :quota_initial : OBJECTION
  Thread.current[:verification_preflight] = %w[5h weekly].map do |label|
    { label:, remaining_pct: 90, reset_at: (Time.now.utc + reset_in).iso8601 }
  end
  config = Struct.new(:root, :digest).new(nil, "profile")
  task = Struct.new(:name, :environment, :instruction, :config, :digest, :environment_image).new("ft-card-reactions",
    Struct.new(:workdir).new("/app"), "Synthetic feature", config, "task", Struct.new(:name).new("image"))
  agent = VerificationModes.const_get("Mode#{mode}Agent").new(profile: profile, model: MODEL)
  agent.define_singleton_method(:model_price) { |_| nil }
  Dir.mktmpdir do |root|
    config.root = Pathname.new(root)
    Dir.mkdir(config.root.join("baselines"))
    CheckEnvironment.baseline_path(task).write(JSON.generate(id: CheckEnvironment.input_id(task)))
    agent.install(task, env)
  end
  response = agent.run(task, env) { |log| log.read }
  raise "Unexpected quota probes" unless Thread.current[:probes] == (stall || failure ? 1 : 0)
  response
ensure
  Thread.current[:verification_preflight] = nil
  Thread.current[:failure_lines] = nil
end

def decision(response)
  JSON.parse(response.artifacts.fetch("timeout_quota.json")).fetch(-1).fetch("decision")
end

silent = simulate(remaining: [40, 0])
raise "Silent stall went to the grader" unless silent.error? && !silent.outcome.scored?
raise "A zero balance alone cannot justify a retry" unless decision(silent) == "ambiguous"
raise "Lost usage" unless silent.usage.steps == 1
puts "Silent timeout with an empty weekly window stopped before grading"

rejection = "Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 2h40m20s."
diagnostic = "AGY_ERROR: " + JSON.generate(short_error: "Unknown diagnostic QZ-17", status: "RESOURCE_EXHAUSTED", error_code: 429, code_kind: "http")
final = JSON.generate(event: "result", result: { status: "ERROR", error: rejection })
[diagnostic, JSON.generate(event: "error", error: VerificationModes::TimeoutQuota::HTTP),
 JSON.generate(VerificationModes::TimeoutQuota::HTTP)].each do |signal|
  [[0, 40], [40, 0], [0, 0]].each do |windows|
    failure = simulate(remaining: windows, diagnostics: [signal])
    raise "Missed confirmed quota rejection" unless failure.error? && decision(failure) == "quota"
    raise "Lost timeout session" unless JSON.parse(failure.raw_result)["exit_code"] == 124
    raise "Lost usage" unless failure.usage.input_tokens == 30 && failure.usage.cached_tokens == 20
  end
end
puts "Current structured HTTP exhaustion plus either empty window authorizes a retry"

def check_hold(**options)
  response = simulate(**options)
  raise "Ambiguity was scored: #{options}" unless response.error? && !response.outcome.scored?
  raise "Ambiguity triggered a retry" unless decision(response) == "ambiguous"
  response
end

["HTTP 429", "RESOURCE_EXHAUSTED", "Model quota exceeded", "Rate limited",
 "Waiting for quota reset", JSON.generate(event: "error", message: "Too Many Requests")].each do |signal|
  check_hold(remaining: [3, 12], diagnostics: [signal])
end
check_hold(remaining: [0, 5], diagnostics: ["HTTP 429"])
check_hold(remaining: [5, 15], diagnostics: [diagnostic, final])
check_hold(remaining: [0, 5], diagnostics: [diagnostic.sub("RESOURCE_EXHAUSTED", "UNAVAILABLE")])
check_hold(remaining: [0, 5], diagnostics: [JSON.generate(event: "message", short_error: rejection, error_code: 429, status: "RESOURCE_EXHAUSTED")])
check_hold(remaining: [0, 5], diagnostics: [JSON.generate(event: "result", result: { status: "SUCCESS", response: rejection })])
check_hold(remaining: [5, 15], reset_in: -1)
check_hold(remaining: ["unknown", 25], diagnostics: ["Model quota exceeded"])
check_hold(remaining: [0, 25], diagnostics: [diagnostic], reset_in: -1)
check_hold(remaining: [0, 25], diagnostics: [diagnostic, diagnostic.sub("429", "503")])
check_hold(remaining: [0, 25], diagnostics: [diagnostic, JSON.generate(event: "result", result: {status: "SUCCESS"})])
check_hold(remaining: [0, 25], diagnostics: [diagnostic.sub('"http"', '"grpc"')])
check_hold(remaining: [0, 25], diagnostics: [JSON.generate(error_code: 429), JSON.generate(status: "RESOURCE_EXHAUSTED")])
check_hold(remaining: [0, 25], diagnostics: [JSON.generate(event: "tool_result", **VerificationModes::TimeoutQuota::HTTP)])
check_hold(remaining: [0, 25], diagnostics: ["Individual quota reached.", final])
puts "Unknown readings, crossed reset, conflicting signals and generic throttling stop without a retry"

[[], ["HTTP 429"], [rejection], [diagnostic.sub("429", "403")], [diagnostic.sub("RESOURCE_EXHAUSTED", "UNKNOWN")],
 [JSON.generate(event: "assistant", **VerificationModes::TimeoutQuota::HTTP)]].each do |lines|
  check_hold(stall: nil, failure: true, remaining: [0, 25], diagnostics: lines)
end
(1..6).each do |mode|
  failed = simulate(mode:, stall: nil, failure: true, remaining: [1, 0], diagnostics: [diagnostic])
  raise "Lost CLI failure" unless failed.error? && decision(failed) == "quota"
  check_hold(mode:, stall: nil, failure: true, remaining: [4, 25], diagnostics: [diagnostic])
  check_hold(mode:, stall: nil, failure: true, remaining: [0, "unknown"], diagnostics: [diagnostic])
end
puts "Every failed invocation probes both windows, including unknown text, without grading uncertain failures"

quota = VerificationModes::TimeoutQuota
now = Time.now.utc
both = %w[5h weekly].map { |label| { label:, remaining_pct: 18, reset_at: (now + 120).iso8601 } }
empty = both.first.merge(remaining_pct: 0)
[[empty], [empty, empty], [empty, both.last.merge(reset_at: now.iso8601)],
 [empty, both.last.merge(remaining_pct: nil)], [empty, both.last.merge(reset_at: nil)]].each do |invalid|
  raise "Invalid quota evidence" unless quota.decision(:exhausted, both, invalid, now, timeout: false) == :ambiguous
end
Dir.mktmpdir do |dir|
  saved = simulate(stall: nil, failure: true, remaining: [0, 16], diagnostics: [diagnostic])
  %w[timeout_quota.json preflight.json].each { |f| File.write("#{dir}/#{f}", saved.artifacts.fetch(f)) }
  File.write("#{dir}/agent.log", diagnostic)
  raise unless quota.archived_decision(dir) == :quota
  File.write("#{dir}/agent.log", "Individual quota reached.")
  begin
    quota.archived_decision(dir)
    raise "Replayed text as a native diagnostic"
  rescue RuntimeError => error
    raise if error.message == "Replayed text as a native diagnostic"
  end
end
puts "Stale, missing, duplicate and contradictory archived evidence rejected"

%i[initial critic revision].each do |phase|
  interrupted = simulate(mode: 6, stall: phase, remaining: ["disabled", 0], diagnostics: [diagnostic])
  raise unless interrupted.error? && decision(interrupted) == "quota"
  check_hold(mode: 6, stall: phase, remaining: ["disabled", 0])
end
blocked = simulate(stall: nil, failure: true, remaining: ["disabled", 0], diagnostics: [diagnostic])
note = JSON.parse(blocked.artifacts.fetch("timeout_quota.json")).fetch(0)
raise unless note["decision"] == "quota" && note["probe_error"].nil? &&
  note["windows"].first == { "label" => "5h", "disabled" => true } && note["windows"].last["remaining_pct"] == 0
Dir.mktmpdir do |dir|
  %w[timeout_quota.json preflight.json].each { |f| File.write("#{dir}/#{f}", blocked.artifacts.fetch(f)) }
  File.write("#{dir}/agent.log", diagnostic)
  raise unless quota.archived_decision(dir) == :quota
end
check_hold(stall: nil, failure: true, remaining: ["disabled", 0], diagnostics: ["HTTP 429"])
check_hold(stall: nil, failure: true, remaining: ["disabled", 0], diagnostics: [diagnostic], reset_in: -1)
masked = { label: "5h", disabled: true }
zero = both.last.merge(remaining_pct: 0)
[[masked, both.last], [masked.merge(remaining_pct: 0), zero], [masked.merge(reset_at: zero[:reset_at]), zero],
 [empty, { label: "weekly", disabled: true }], [masked, zero.merge(reset_at: now.iso8601)]].each do |invalid|
  raise unless quota.decision(:exhausted, both, invalid, now, timeout: false) == :ambiguous
end
raise unless quota.decision(:exhausted, [masked, zero], [empty, zero], now, timeout: false) == :ambiguous
["disabled", "SECRET_UNKNOWN"].each do |bad|
  held = check_hold(stall: nil, failure: true, remaining: [bad, 4], diagnostics: [diagnostic])
  raw = held.artifacts.fetch("timeout_quota.json")
  reason = JSON.parse(raw).first["probe_error"]
  raise unless reason && reason.include?("5h") && !raw.include?("SECRET_UNKNOWN")
end
puts "Disabled 5h handling, redacted diagnostics, phase checks and receipt replay passed"

%i[initial critic revision].each_with_index do |stall, i|
  timed_out = simulate(mode: 6, stall:, remaining: [0, 20], diagnostics: [diagnostic])
  raise "No quota retry for #{stall}" unless timed_out.error? && decision(timed_out) == "quota"
  raise "Continued after #{stall}" unless Thread.current[:env].calls.map(&:first) == %i[initial critic revision].take(i + 1)
  raise "Lost recorded tokens for #{stall}" unless timed_out.usage.cached_tokens == (i + 1) * 20
  raise "Missing session" if i >= 1 && !timed_out.artifacts.key?("critic_session.json")
  raise "Lost diagnostic" if stall == :critic && !timed_out.artifacts.fetch("critic.log").include?(diagnostic)
  raise "Missing revision log" if i == 2 && !timed_out.artifacts.key?("revision.log")
  note = JSON.parse(timed_out.artifacts.fetch("timeout_quota.json")).fetch(0)
  raise note.inspect unless note.values_at("phase", "decision") == [%w[solver critic revision][i], "quota"]
  check_hold(mode: 6, stall:, remaining: [45, 0])
end
puts "Each Mode 6 deadline resolves quota before any later phase and preserves available usage"

quoted = %w[message assistant tool_result tool_call].map do |event|
  JSON.generate(event:, message: "Model quota exceeded", content: "HTTP 429")
end
(1..6).each do |mode|
  ordinary = simulate(remaining: [1, 1], mode:, diagnostics: quoted)
  raise "Model text changed timeout policy" if ordinary.error? || !ordinary.outcome.scored?
  raise unless decision(ordinary) == "ordinary"
  raise unless JSON.parse(ordinary.artifacts.fetch("timeout_quota.json")).first["decision"] == "ordinary"
  check_hold(remaining: [0, 32], mode:, diagnostics: quoted)
  complete = simulate(remaining: [0, 0], mode:, stall: nil)
  raise unless complete.outcome.completed? && !complete.artifacts.key?("timeout_quota.json")
end
puts "All six modes keep ordinary outcomes, ignore quoted text and skip probes on success"
check_hold(remaining: [30, 50], diagnostics: ['Model quota exceeded{"event":"progress"}'])
check_hold(remaining: [30, 50], no_init: true)
puts "Missing initialization and diagnostics sharing a line with an event fail closed"

Thread.current[:finish] = "interrupted"
(1..6).each do |mode|
  result = simulate(remaining: [100, 100], mode:)
  raise "Deadline misclassified in mode #{mode}" unless result.outcome.agent_timeout? && !result.error? &&
    decision(result) == "ordinary"
  raw = JSON.parse(result.raw_result)
  raise unless raw["outcome"] == "agent_timeout" && raw.dig("streams", 0, -1, "result", "status") == "ERROR" &&
    raw["exit_code"] == 124 && result.usage.steps == 1
  raise unless Thread.current[:env].calls.map(&:first) == [:initial]
end
%i[critic revision].each do |stall|
  result = simulate(remaining: [42, 36], mode: 6, stall:)
  report = JSON.parse(result.artifacts.fetch("critic.json"))
  raise unless !result.error? && decision(result) == "ordinary" && Thread.current[:env].calls.last.first == stall
  if stall == :critic
    raise unless report["status"] == "review_timeout" && result.outcome.completed? && !report["verdict"]
  else
    raise unless result.outcome.agent_timeout? && report["status"] == "revision_triggered"
  end
end
check_hold(remaining: [100, 100], no_init: true)
check_hold(remaining: [100, 100], diagnostics: [diagnostic])
check_hold(remaining: [100, 100], diagnostics: [final])
check_hold(remaining: [100, 100], diagnostics: ['AGY_ERROR: {"error_code":503}'])
check_hold(remaining: [100, 100], reset_in: -1)
check_hold(remaining: [100, 0])
check_hold(remaining: [100, "unknown"])
raise unless decision(simulate(remaining: [100, 0], diagnostics: [diagnostic])) == "quota"
Thread.current[:other_id] = "different-session"
check_hold(remaining: [100, 100])
Thread.current[:other_id] = nil
Thread.current[:finish] = "internal_error"
check_hold(remaining: [100, 100])
[nil, "interrupted"].each do |reason|
  Thread.current[:finish] = reason
  Thread.current[:early] = 60
  check_hold(remaining: [45, 76])
  Thread.current[:early] = nil
  Thread.current[:fired] = false
  check_hold(remaining: [45, 76])
  Thread.current[:fired] = true
end
puts "Only the harness deadline can resolve an interrupted CLI record, across all modes and phases"
