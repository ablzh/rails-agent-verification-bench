# frozen_string_literal: true

require_relative "support/agy_fixture"
require "pathname"

def simulate(remaining:, stall: :initial, diagnostics: [], mode: 1, reset_in: 1800, no_init: false)
  profile = Struct.new(:timeout, :step_limit, :exec_timeout, :max_output_tokens, :cost_limit).new(5400)
  env = Thread.current[:env] = InMemoryRunner.new(600)
  Thread.current[:remaining], Thread.current[:stall] = remaining, stall
  Thread.current[:diagnostics], Thread.current[:probes] = diagnostics, 0
  Thread.current[:no_init] = no_init
  Thread.current[:reply] = OBJECTION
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
  raise "Unexpected quota probes" unless Thread.current[:probes] == (stall ? 1 : 0)
  response
ensure
  Thread.current[:verification_preflight] = nil
end

def result(response)
  { "outcome" => JSON.parse(JSON.generate(response.outcome.as_json)) }
end

silent = simulate(remaining: [40, 0])
raise "Silent stall went to the grader" unless silent.error? && !silent.outcome.scored?
raise "A zero balance alone cannot justify a retry" if Series.quota_error?(result(silent))
raise "Lost usage" unless silent.usage.steps == 1
puts "Silent timeout with an empty weekly window stopped before grading"

rejection = "Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 2h40m20s."
diagnostic = JSON.generate(short_error: rejection, status: "RESOURCE_EXHAUSTED", error_code: 429, code_kind: "http")
final = JSON.generate(event: "result", result: { status: "ERROR", error: rejection })
["Model quota exceeded", "Individual quota reached.", diagnostic, final,
 JSON.generate(event: "error", error: { message: "Quota exhausted" }),
 JSON.generate(event: "error", code: "QUOTA_EXCEEDED")].each do |signal|
  [[0, 40], [40, 0], [0, 0]].each do |windows|
    failure = simulate(remaining: windows, diagnostics: [signal])
    raise "Missed confirmed quota rejection" unless failure.error? && Series.action(result(failure), 1, 3) == :quota
    raise "Lost timeout session" unless JSON.parse(failure.raw_result)["exit_code"] == 124
    raise "Lost usage" unless failure.usage.input_tokens == 30 && failure.usage.cached_tokens == 20
  end
end
puts "Explicit CLI rejections corroborated by either exhausted window trigger clean retries"

def check_hold(**options)
  response = simulate(**options)
  raise "Ambiguity was scored: #{options}" unless response.error? && !response.outcome.scored?
  begin
    Series.action(result(response), 1, 3)
    raise "Ambiguity triggered a retry"
  rescue RunControl::Failure => e
    raise unless e.message.include?("timeout_quota.json")
  end
  response
end

["HTTP 429", "RESOURCE_EXHAUSTED", "Model quota exceeded", "Rate limited",
 "Waiting for quota reset", JSON.generate(event: "error", message: "Too Many Requests")].each do |signal|
  check_hold(remaining: [3, 12], diagnostics: [signal])
end
check_hold(remaining: [0, 5], diagnostics: ["HTTP 429"])
check_hold(remaining: [5, 15], diagnostics: [diagnostic, final])
check_hold(remaining: [0, 5], diagnostics: [diagnostic.sub(rejection, "Too many requests")])
check_hold(remaining: [0, 5], diagnostics: [JSON.generate(event: "message", short_error: rejection, error_code: 429, status: "RESOURCE_EXHAUSTED")])
check_hold(remaining: [0, 5], diagnostics: [JSON.generate(event: "result", result: { status: "SUCCESS", response: rejection })])
check_hold(remaining: [5, 15], reset_in: -1)
check_hold(remaining: ["unknown", 25], diagnostics: ["Model quota exceeded"])
puts "Unknown readings, crossed reset, conflicting signals and generic throttling stop without a retry"

%i[initial critic revision].each_with_index do |stall, i|
  timed_out = simulate(mode: 6, stall:, remaining: [0, 20], diagnostics: ["Model quota exceeded"])
  raise "No quota retry for #{stall}" unless timed_out.error? && Series.action(result(timed_out), 1, 3) == :quota
  raise "Continued after #{stall}" unless Thread.current[:env].calls.map(&:first) == %i[initial critic revision].take(i + 1)
  raise "Lost recorded tokens for #{stall}" unless timed_out.usage.cached_tokens == (i + 1) * 20
  raise "Missing session" if i >= 1 && !timed_out.artifacts.key?("critic_session.json")
  raise "Lost diagnostic" if stall == :critic && !timed_out.artifacts.fetch("critic.log").include?("Model quota exceeded")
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
  raise unless Series.action(result(ordinary), 1, 3) == :done
  raise unless JSON.parse(ordinary.artifacts.fetch("timeout_quota.json")).first["decision"] == "ordinary"
  check_hold(remaining: [0, 32], mode:, diagnostics: quoted)
  complete = simulate(remaining: [0, 0], mode:, stall: nil)
  raise unless complete.outcome.completed? && !complete.artifacts.key?("timeout_quota.json")
end
puts "All six modes keep ordinary outcomes, ignore quoted text and skip probes on success"
check_hold(remaining: [30, 50], diagnostics: ['Model quota exceeded{"event":"progress"}'])
check_hold(remaining: [30, 50], no_init: true)
puts "Missing initialization and diagnostics sharing a line with an event fail closed"
