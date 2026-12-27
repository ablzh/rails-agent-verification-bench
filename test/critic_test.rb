require_relative "support/agy_fixture"

text = "ю" + "字" * 180_000
messages = VerificationModes::Reviewer.messages(text)
raise "Lost bytes" unless messages.size == 5 && messages.map { |s| s[/<part>(.*)<\/part>/m, 1] }.join == text
items = messages.map { |m| { "type" => "USER_INPUT", "content" => m } }
raise "Shortened review accepted" if VerificationModes::Reviewer.delivered?(items.drop(1), text)
raise "Wrong order accepted" if VerificationModes::Reviewer.delivered?(items.reverse, text)

# Model a CLI that omits the private-use character from its input log.
reviewer = VerificationModes::Reviewer
source = "x\uF8FFy"
sent = reviewer.messages(source).first
logged = [{ "type" => "USER_INPUT", "content" => sent.delete("\uF8FF") }]
raise "Lost U+F8FF in transit" unless reviewer.delivered?(logged, source)
raise "Missing reversible marker" unless sent.end_with?("x[[U+F8FF]]y")
raise "Accepted silent omission" if reviewer.delivered?([{ "type" => "USER_INPUT", "content" => "xy" }], source)
literal = "Leave [[U+F8FF]], [[1:U+E000]], \\uF8FF, 字, \t, \u00A0 and \uFE0F as written."
raise unless reviewer.messages(literal) == [literal]
private_use = [0xE000, 0xF8FF, 0xF0000, 0xFFFFD, 0x100000, 0x10FFFD].pack("U*")
boundaries = reviewer.messages(private_use).first.lines.last
raise "Private Use ranges incomplete" unless boundaries ==
  "[[U+E000]][[U+F8FF]][[U+F0000]][[U+FFFFD]][[U+100000]][[U+10FFFD]]"
neighbors = [0xD7FF, 0xF900, 0xEFFFF, 0xFFFFE, 0xFFFFF, 0x10FFFE].pack("U*")
raise "Changed ordinary code points" unless reviewer.messages(neighbors) == [neighbors]
large = literal + ("a" * 127_901 + "字\uF8FF\uF8FF") * 4 + "b" * 70_000
parts = reviewer.messages(large.b)
raise "Wrong part count" unless parts.size == 5
wire = parts.map { |s| s[/<part>(.*)<\/part>/m, 1] }.join
header, body = wire.split("\n", 2)
marker = body[/\[\[\d+:U\+F8FF\]\]/]
raise "Missing escape legend" unless marker && header.include?(marker.split("U+").first)
raise "Ambiguous escape" if large.include?(marker) || body.scan(marker).size != 8
raise "Review not reversible" unless body.gsub(marker, "\uF8FF") == large
entries = parts.map { |s| { "type" => "USER_INPUT", "content" => s.delete("\uF8FF") } }
raise unless reviewer.delivered?(entries, large)
entries[3]["content"] = entries[3]["content"].sub(marker, "")
raise "Accepted a missing marker" if reviewer.delivered?(entries, large)
logged_input = ->(s) { [{ "type" => "USER_INPUT", "content" => s }] }
wrapped = "<USER_REQUEST>\n#{sent}\n</USER_REQUEST>\n<ADDITIONAL_METADATA>"
raise "Native request lost" unless reviewer.delivered?(logged_input.call(wrapped), source)
raise "Accepted extra payload" if reviewer.delivered?(logged_input.call(wrapped.sub(sent, sent + "!")), source)
raise "Accepted missing whitespace" if reviewer.delivered?(logged_input.call("x"), "x\n")
raise "Accepted duplicate input" if reviewer.delivered?(logged * 2, source)

# Exhaust the BMP and both supplementary private-use areas in one input.
all = [(0xE000..0xF8FF), (0xF0000..0xFFFFD), (0x100000..0x10FFFD)].flat_map(&:to_a).pack("U*")
payloads = reviewer.messages(all).map { |s| s[/<part>(.*)<\/part>/m, 1] }
payloads.first.slice!(/\A.*?\n/)
decoded = payloads.map do |chunk|
  raise "Invalid payload length" unless chunk.bytesize <= 128_000 && chunk.valid_encoding?
  raise "Split or missing escape" unless chunk.match?(/\A(?:\[\[U\+[0-9A-F]{4,6}\]\])+\z/)
  chunk.scan(/\[\[U\+([0-9A-F]+)\]\]/).flatten.map(&:hex).pack("U*")
end.join
raise "Private Use round trip failed" unless decoded == all
puts "All #{all.length} private-use characters round-tripped without changing surrounding Unicode"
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
