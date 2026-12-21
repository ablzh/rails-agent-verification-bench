# Exercise the real Mode 6 and pinned Antigravity code with synthetic, in-memory agy responses.
# Run from the benchmark root with bundle exec ruby. No I/O with an agent or Docker.
require "bundler/setup"
ENV["LEMANS_ANTIGRAVITY_AUTH_FILE"] = File.expand_path(__FILE__) # credential-free test
require_relative "../lib/modes"
ID = "12345678-1234-1234-1234-123456789012"
MODEL = "gemini-helium-xhigh"
Receipt = Struct.new(:output, :duration, :exit_code) do
  def success? = exit_code == 0
  def open_output
    yield StringIO.new(output) if block_given?
  end
end
module MemorySession
  def prepare(*) = nil
  def close = nil
  def collect(id, prior:)
    transcript = Array(prior&.fetch("transcript")).dup
    if Thread.current[:prompt]
      Thread.current[:prompt].each { |s| transcript << { "type" => "USER_INPUT", "content" => s } }
      Thread.current[:prompt] = nil
    end
    transcript << { "step_index" => transcript.size, "type" => "PLANNER_RESPONSE", "model" => MODEL,
                    "input_tokens" => 10, "cache_read_tokens" => 20, "output_tokens" => 5 }
    { "conversation_id" => id, "transcript" => transcript, "database" => Base64.strict_encode64("SQLite format 3\0"), "subagents" => {} }
  end
end
AntigravityAgent::Session.prepend(MemorySession)
module FakeCritic
  def sandbox(*)
    yield Thread.current.fetch(:env)
  end
end
Provider.singleton_class.prepend(FakeCritic)
class InMemoryRunner
  attr_reader :calls
  def initialize(first)
    @first = first
    @calls = []
  end
  def exec!(*) = Receipt.new("1.6.1", 0, 0)
  def upload(*args)
    line = File.readlines(args.first)
    Thread.current[:prompt] = line.map do |row|
      data = JSON.parse(row)
      raise "Invalid transport" unless data["event"] == "user"
      data.fetch("message").fetch("content")
    end
  end
  def exec(command, timeout: nil, **)

    return Receipt.new("", 0, 0) unless command.include?("agy --mode")
    kind = command.include?("lemans-critic") ? :critic : (command.include?("--conversation") ? :revision : :initial)
    @calls << [kind, timeout]
    factor = kind == :revision ? 2 : 1
    usage = { input_tokens: 10*factor, output_tokens: 5*factor, cache_read_tokens: 20*factor, thinking_tokens: 1*factor, total_tokens: 15*factor }
    lines = [JSON.generate(event: "init", conversation_id: ID)]
    if kind == :critic && Thread.current[:reply] == :timeout
      return Receipt.new(lines.join("\n"), 300, 124)
    end
    if kind == :initial && @first == 4500
      return Receipt.new(lines.join("\n"), @first, 124)
    end
    lines << JSON.generate(event: "result", result: { conversation_id: ID, status: "SUCCESS", usage: usage, response: kind == :critic ? Thread.current[:reply] : "done" })
    Receipt.new(lines.join("\n"), kind == :initial ? @first : 300, 0)
  end
end
text = "ю" + "字" * 180_000
messages = VerificationModes::Reviewer.messages(text)
raise "Lost bytes" unless messages.size == 5 && messages.map { |s| s[/<part>(.*)<\/part>/m, 1] }.join == text
items = messages.map { |m| { "type" => "USER_INPUT", "content" => m } }
raise "Shortened review accepted" if VerificationModes::Reviewer.delivered?(items.drop(1), text)
raise "Wrong order accepted" if VerificationModes::Reviewer.delivered?(items.reverse, text)
config = Lemans::Config.load_file("work/bench-ready")
failures = 0
cases = [600, 2700, 4500].map { |duration| [duration, "Review this issue"] }
(cases + [[600, "APPROVED"], [600, ""], [600, :timeout], [600, :empty]]).each do |duration, reply|
  Thread.current[:reply] = reply
  agent = VerificationModes::Mode6Agent.allocate
  Lemans::Agent.instance_method(:initialize).bind_call(agent, profile: config.agent, model: MODEL)
  agent.define_singleton_method(:model_price) { |_| nil }
  env = InMemoryRunner.new(duration)
  agent.instance_variable_set(:@version, "1.6.1")
  Thread.current[:env] = env
  agent.define_singleton_method(:capture_working_diff) { |*| reply == :empty ? "" : "diff --git a/foo b/foo\n" + "x"*140000 }
  agent.define_singleton_method(:clock) { Thread.current[:virtual].shift || raise("unexpected timer call") }
  artifacts = {}
  Thread.current[:virtual] = [0, duration, duration + 300]
  result = agent.send(:run_mode6_with_critic, config.tasks.first, env, "/app", artifacts) {}
  Thread.current[:virtual] = nil
  report = JSON.parse(artifacts["critic.json"])
  unless reply == "Review this issue"
    status = { "APPROVED" => "completed_approved", :empty => "skipped_empty_diff" }.fetch(reply, "review_error")
    raise report.to_s unless report["status"] == status && result.error? == (status == "review_error") && !env.calls.assoc(:revision)
    puts "#{status} handled"
    next
  end
  raise "Missing revision log" unless artifacts["revision.log"]&.include?("SUCCESS")
  expected = 5400 - duration - 300
  actual = env.calls.assoc(:revision)&.last
  puts "first=#{duration}s critic=300s revision expected=#{expected}s observed=#{actual || "not called"} calls=#{env.calls.inspect}"
  puts "  report=#{report.slice("status", "revision_status", "verdict")} outcome=#{result.outcome.name} scored=#{result.outcome.scored?}"
  expected_cache = 20 * env.calls.size
  puts "  cache_read expected=#{expected_cache} observed=#{result.usage.cached_tokens}"
  failures += 1 if actual != expected || result.usage.cached_tokens != expected_cache
end
exit 1 if failures.positive?
