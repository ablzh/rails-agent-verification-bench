require_relative "support/agy_fixture"

profile = Struct.new(:timeout, :step_limit, :exec_timeout, :max_output_tokens, :cost_limit).new(5400)
environment = Struct.new(:workdir).new("/app")
task = Struct.new(:instruction, :environment, :config, :name).new("Synthetic feature", environment, nil, "ft-card-reactions")
Thread.current[:verification_preflight] = Provider.quota(nil)
def simulate_review(profile, task, duration, reply, setup: 0, upload: 0)
  Thread.current[:reply] = reply
  agent = VerificationModes::Mode6Agent.new(profile: profile, model: MODEL)
  agent.define_singleton_method(:model_price) { |_| nil }
  env = InMemoryRunner.new(duration)
  agent.install(task, env)
  Thread.current[:env] = env
  agent.define_singleton_method(:capture_working_diff) { |*| reply == :empty ? "" : "private diff " + "x"*140000 }
  agent.define_singleton_method(:clock) { Thread.current[:virtual] }
  Thread.current[:virtual] = 0
  env.define_singleton_method(:upload) do |src, dst|
    Thread.current[:virtual] += setup if dst == "/run/first.patch"
    Thread.current[:virtual] += upload if dst == "/run/revision-input"
    if dst == "/run/review-prompt"
      raise "Diff was passed in the request" if File.read(src).include?("private diff")
    end
    super(src, dst)
  end
  result = agent.run(task, env) {}
  report = JSON.parse(result.artifacts.fetch("critic.json"))
  raise unless result.usage.cached_tokens == 20 * env.calls.size
  [result, report, env.calls]
ensure
  Thread.current[:virtual] = nil
end

[600, 2700, 4500, 4620].each do |duration|
  result, report, calls = simulate_review(profile, task, duration, OBJECTION)
  raise report.inspect unless report["status"] == "revision_triggered" && report["tree_verified"] &&
    report["unchanged"] && report["independent"] && result.artifacts["revision.log"].include?("SUCCESS")
  raise calls.inspect unless calls == [[:initial, 5400], [:critic, 5400-duration], [:revision, 5100-duration]]
end
_, _, calls = simulate_review(profile, task, 4200, OBJECTION, setup: 420)
raise calls.inspect unless calls.last == [:revision, 480]
[[600, "APPROVED", "completed_approved"], [600, "", "review_error"],
 [600, "Still reviewing", "review_error"], [600, OBJECTION.lines.take(3).join, "review_error"],
 [600, :empty, "skipped_empty_diff"], [600, :timeout, "review_timeout"],
 [5400, "APPROVED", "no_review_time"], [5100, OBJECTION, "no_revision_time"],
 [5370, "APPROVED", "preparation_timeout"]].each do |duration, reply, expected|
  result, report, calls = simulate_review(profile, task, duration, reply, setup: duration == 5370 ? 30 : 0)
  raise report.inspect unless report["status"] == expected && result.error? == (expected == "review_error") && !calls.assoc(:revision)
end
late_upload, late_status, invocation = simulate_review(profile, task, 5099, OBJECTION, upload: 1)
late_phases = JSON.parse(late_upload.artifacts.fetch("phases.json"))
raise "Phantom revision" if invocation.assoc(:revision) || late_status["status"] != "no_revision_time" ||
  late_phases["intervals"].any? { |item| item["phase"] == "revision" } || late_phases.key?("revision_start")
_, _, late = simulate_review(profile, task, 5370, :timeout)
raise unless late.last == [:critic, 30]
%i[quota_initial quota_critic quota_revision].each do |reply|
  result, report, calls = simulate_review(profile, task, 600, reply)
  raise report.inspect unless result.error? && result.error.match?(/quota exceeded/i)
end
puts "Full shared deadline, preparation, partial review, quota, isolated verdict and single return passed"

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
