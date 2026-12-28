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
 [600, "   \n", "review_error"], [600, :broken_review, "review_error"],
 [600, :empty, "skipped_empty_diff"], [600, :timeout, "review_timeout"],
 [5400, "APPROVED", "no_review_time"], [5100, OBJECTION, "no_revision_time"],
 [5370, "APPROVED", "preparation_timeout"]].each do |duration, reply, expected|
  result, report, calls = simulate_review(profile, task, duration, reply, setup: duration == 5370 ? 30 : 0)
  raise report.inspect unless report["status"] == expected && result.error? == (expected == "review_error") && !calls.assoc(:revision)
end
def verify_result(result)
  Dir.mktmpdir do |dir|
    result.artifacts.merge("agent.result.json" => result.raw_result).each do |name, data|
      FileUtils.mkdir_p(File.dirname("#{dir}/#{name}"))
      File.binwrite("#{dir}/#{name}", data)
    end
    SessionEvidence.verify_phases!(dir, 6, MODEL)
    yield dir if block_given?
  end
end

["APPROVED", " \n **APPROVED**. ", "`APPROVED.`", "### APPROVED .", "```\nAPPROVED\n```"].each do |answer|
  res, report, calls = simulate_review(profile, task, 600, answer)
  raise report.inspect unless report["status"] == "completed_approved" && report["critique"] == answer && calls.size == 2
  verify_result(res)
end
["NOT APPROVED", "APPROVED. Fix the scope.", "APPROVED\n- Missing access check",
 "  The update accepts an empty token.\n\nReject it. \n", OBJECTION.lines.take(3).join,
 "Impact: no output", "Still reviewing", "~~APPROVED~~", "APPROVED?"].each do |answer|
  res, report, calls = simulate_review(profile, task, 600, answer)
  raise report.inspect unless report["status"] == "revision_triggered" && report["critique"] == answer &&
    calls.map(&:first) == %i[initial critic revision] && res.artifacts.fetch("feedback.txt").end_with?("#{answer}\n")
  verify_result(res) do |dir|
    # Even a matching prompt and receipt cannot replace the native verdict.
    raw = Results.read("#{dir}/agent.result.json")
    raw["transcript"].find { |e| e["type"] == "USER_INPUT" }["content"] = "shortened"
    File.write("#{dir}/agent.result.json", JSON.generate(raw))
    File.write("#{dir}/feedback.txt", "shortened")
    begin
      SessionEvidence.verify_phases!(dir, 6, MODEL)
      raise "Changed handoff accepted"
    rescue RuntimeError => e
      raise unless e.message == "Changed reviewer handoff"
    end
  end
end
puts "Formatted approval, unstructured criticism, mixed replies and exact handoff verified"

late_upload, late_status, invocation = simulate_review(profile, task, 5099, OBJECTION, upload: 1)
late_phases = JSON.parse(late_upload.artifacts.fetch("phases.json"))
raise "Phantom revision" if invocation.assoc(:revision) || late_status["status"] != "no_revision_time" ||
  late_phases["intervals"].any? { |item| item["phase"] == "revision" } || late_phases.key?("revision_start")
_, _, late = simulate_review(profile, task, 5370, :timeout)
raise unless late.last == [:critic, 30]
%i[quota_initial quota_critic quota_revision].each do |reply|
  [[0, 38], [20, 0], [0, 0], ["disabled", 0], ["disabled", 9], [12, 30], ["unknown", 0]].each do |windows|
    Thread.current[:remaining], Thread.current[:probes] = windows, 0
    result, _, calls = simulate_review(profile, task, 600, reply)
    raise "Lost diagnostic" unless result.error? && !result.outcome.scored? && result.error.include?("QZ-17")
    raise "Continued after rejection" unless calls.last.first == reply.to_s.delete_prefix("quota_").to_sym
    raise "Expected a single fresh measurement" unless Thread.current[:probes] == 1
    notes = JSON.parse(result.artifacts.fetch("timeout_quota.json"))
    empty = windows == ["disabled", 0] || (windows.all?(Integer) && windows.include?(0))
    expected = empty ? "quota" : "ambiguous"
    phase = { quota_initial: "solver", quota_critic: "critic", quota_revision: "revision" }.fetch(reply)
    raise "Invalid quota decision" unless notes.one? && notes.first.values_at("phase", "decision") == [phase, expected]
    next if phase == "solver"
    Dir.mktmpdir do |dir|
      log = VerificationModes::TimeoutQuota::LOGS.fetch(phase)
      [log, "preflight.json", "timeout_quota.json"].each { |f| File.binwrite("#{dir}/#{f}", result.artifacts.fetch(f)) }
      raise "Wrong archived phase" unless VerificationModes::TimeoutQuota.archived_decision(dir).to_s == expected
    end
  end
end
Thread.current[:remaining] = nil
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
