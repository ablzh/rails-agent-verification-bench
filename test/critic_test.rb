require_relative "support/agy_fixture"

text = "ю" + "字" * 180_000
messages = VerificationModes::Reviewer.messages(text)
raise "Lost bytes" unless messages.size == 5 && messages.map { |s| s[/<part>(.*)<\/part>/m, 1] }.join == text
items = messages.map { |m| { "type" => "USER_INPUT", "content" => m } }
raise "Shortened review accepted" if VerificationModes::Reviewer.delivered?(items.drop(1), text)
raise "Wrong order accepted" if VerificationModes::Reviewer.delivered?(items.reverse, text)
profile = Struct.new(:timeout, :step_limit, :exec_timeout, :max_output_tokens, :cost_limit).new(5400)
environment = Struct.new(:workdir).new("/app")
task = Struct.new(:instruction, :environment, :config, :name).new("Synthetic feature", environment, nil, "ft-card-reactions")
Thread.current[:verification_preflight] = Provider.quota(nil)
failures = 0
cases = [600, 2700, 4500].map { |duration| [duration, "Review this issue"] }
(cases + [[600, "APPROVED"], [600, ""], [600, :timeout], [600, :empty], [600, :quota_initial], [600, :quota_critic], [600, :quota_revision]]).each do |duration, reply|
  Thread.current[:reply] = reply
  agent = VerificationModes::Mode6Agent.new(profile: profile, model: MODEL)
  agent.define_singleton_method(:model_price) { |_| nil }
  env = InMemoryRunner.new(duration)
  agent.install(task, env)
  Thread.current[:env] = env
  agent.define_singleton_method(:capture_working_diff) { |*| reply == :empty ? "" : "diff --git a/foo b/foo\n" + "x"*140000 }
  agent.define_singleton_method(:clock) { Thread.current[:virtual].shift || raise("unexpected timer call") }
  Thread.current[:virtual] = [0, duration, duration + 300]
  result = agent.run(task, env) {}
  artifacts = result.artifacts
  Thread.current[:virtual] = nil
  report = JSON.parse(artifacts["critic.json"])
  if reply.to_s.start_with?("quota_")
    raise unless result.outcome.status == :agent_error && result.error.match?(/quota exceeded/i)
    raise unless result.usage.cached_tokens == 20 * env.calls.size
    raise if reply != :quota_initial && !artifacts.key?("critic_session.json")
    raise if reply == :quota_revision && !artifacts.key?("revision.log")
    puts "#{reply} preserved session and usage"
    next
  end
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

ENV["LEMANS_ANTIGRAVITY_AUTH_FILE"] = "#{__FILE__}.absent"
ENV["GEMINI_API_KEY"] = "synthetic"
[VerificationModes::Mode6Agent, VerificationModes::Reviewer].each do |klass|
  begin
    klass.new(profile: profile, model: MODEL)
    raise "API key fallback"
  rescue RuntimeError => e
    raise unless e.message == "Missing subscription credential"
  end
end
puts "Missing OAuth stopped the solver and reviewer with an API key present"
