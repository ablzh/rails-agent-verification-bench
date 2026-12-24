# frozen_string_literal: true

# Offline behavioral tests. No provider, model, real schedule or Docker required.
require "bundler/setup"
require "tmpdir"
require_relative "../analysis/storage_sensitivity/failure"

def assert(condition, label)
  raise label unless condition
end

def visible_log
  <<~LOG
    Running 1542 tests in parallel using 2 processes
    Run options: --seed 13570

    # Running:
    ....F...

    Failure:
    Storage::TotaledTest#test_materialize_storage_updates_cursor_to_latest_entry [test/models/storage/totaled_test.rb:94]:
    --- expected
    +++ actual
    @@ -1,3 +1,3 @@
     # encoding: US-ASCII
     #    valid: true
    -"#{0x0193_a123_4567_7000_8000_0000_0000_0001.to_s(36).rjust(25,"0")}"
    +"#{0x0193_a123_4567_7000_8000_0000_0000_0002.to_s(36).rjust(25,"0")}"

    bin/rails test test/models/storage/totaled_test.rb:88

    Finished in 20.0s
    1542 runs, 5829 assertions, 1 failures, 0 errors, 2 skips
  LOG
end

assert(StorageSensitivity.signature?(visible_log), "Missed same-millisecond UUID inversion")

expected, actual = visible_log.scan(/^[-+]"(.+)"/).flatten
[
  visible_log.sub(actual, expected),
  visible_log.sub(actual, (actual.to_i(36) + (1 << 80)).to_s(36).rjust(25, "0")),
  visible_log.sub(expected, (actual.to_i(36) + 1).to_s(36).rjust(25, "0")),
  visible_log.sub(actual, (actual.to_i(36) + (1 << 76)).to_s(36).rjust(25, "0")),
  visible_log.sub(expected, (expected.to_i(36) - (1 << 62)).to_s(36).rjust(25, "0")),
  visible_log.sub("1 failures", "2 failures"), visible_log.sub("0 errors", "1 errors"),
  visible_log.sub("rb:94", "rb:92"), visible_log.sub("latest_entry", "other"),
  visible_log + "Failure:\n", visible_log + visible_log, visible_log.lines[0...-1].join,
  visible_log.sub("Failure:", "Error:"), visible_log.sub("Failure:", "Failure:\nFailure:")
].each { |text| assert(!StorageSensitivity.signature?(text), "Ambiguous signature matched") }

def selection(**changes)
  args = { task: "ft-card-reactions", reward: 0.0, evidence: { "visible_exit" => 1 },
           log: visible_log, changed: ["app/controllers/cards_controller.rb"], flagged: false }
  StorageSensitivity.classify(**args.merge(changes))
end

assert(selection == "eligible", "Unrelated solution rejected")
assert(selection(reward: 1.0) == "other", "Passing grade eligible")
assert(selection(evidence: { "visible_exit" => 1, "hidden_exit" => 1 }) == "other", "Hidden failure eligible")
assert(selection(log: visible_log.sub("1 failures", "2 failures")) == "unverified", "Co-failure eligible")
assert(selection(task: "ft-active-storage-tracking") == "excluded", "Removed upstream test eligible")
assert(selection(flagged: true) == "excluded", "Flagged patch eligible")
%w[test/models/storage/totaled_test.rb app/models/storage/entry.rb app/models/concerns/storage/totaled.rb
   app/models/account/storage.rb app/models/account.rb lib/rails_ext/active_record_uuid_type.rb
   config/initializers/uuid_primary_keys.rb test/test_helper.rb db/migrate/20260101_edit_storage.rb
   config/environments/test.rb test/fixtures/accounts.yml].each do |path|
  assert(selection(changed: [path]) == "excluded", "Unprotected #{path}")
end
puts "Strict storage signature, failed controls and source exclusions passed"

require_relative "../analysis/storage_sensitivity/recheck"

def verify_once(root, binding, &verify)
  StorageSensitivity.recheck(root, binding, "patch", ["alpha", "beta"], &verify)
end

def passing_verifier(patch)
  assert(patch == "patch", "Wrong submission")
  yield "verifier.log", "Synthetic visible and hidden output\n"
  yield "evidence.json", JSON.generate(visible_exit: 0, hidden_exit: 0, checks: 2)
  yield "checks.json", JSON.generate(checks: { alpha: "pass", beta: "fail (allowed)" },
                                    grading: { base_reward: 0.75, points: { beta: 1 } }, failures: [])
  0.75
end

identity = { "cell_id" => "r1__ft-card-reactions__mode1-baseline", "series" => "a", "trial" => "t1",
             "patch_sha256" => Digest::SHA256.hexdigest("patch") }

Dir.mktmpdir do |root|
  result = verify_once(root, identity, &method(:passing_verifier))
  assert(result.values_at("status", "reward") == ["measured", 0.75], "Lost fractional reward")
  copy = verify_once(root, identity) { raise "Already replayed" }
  assert(result == copy, "Replayed a measured case on resume")
  assert(File.read("#{root}/#{identity["cell_id"]}/verifier.log").include?("Synthetic"), "Missing replay log")
end

def refuses(error)
  yield
  raise "Operation should have failed"
rescue RuntimeError => e
  raise unless e.message.include?(error)
end

def rejected_verifier(log)
  lambda do |_patch, &record|
    record.call("verifier.log", log)
    record.call("evidence.json", '{"visible_exit":1}')
    0.0
  end
end

Dir.mktmpdir do |root|
  verify_once(root, identity, &method(:passing_verifier))
  refuses("Stale") { verify_once(root, identity.merge("trial" => "other")) }
  refuses("Changed patch") { StorageSensitivity.recheck(root, identity, "replacement", []) }
  File.write("#{root}/#{identity["cell_id"]}/verifier.log", "changed")
  refuses("Changed recheck evidence") { verify_once(root, identity) }
end

Dir.mktmpdir do |root|
  catch(:crash) { verify_once(root, identity) { throw :crash } }
  state = verify_once(root, identity, &method(:passing_verifier))
  assert(state == { "status" => "interrupted" }, "Interrupted recheck resampled")
end

{ "recurrence" => rejected_verifier(visible_log),
  "technical_error" => ->(_patch) { raise "Offline environment failed" },
  "measured" => rejected_verifier(visible_log.sub("latest_entry", "another_case")) }.each do |status, verifier|
  Dir.mktmpdir do |root|
    first = verify_once(root, identity, &verifier)
    assert(first["status"] == status && first["reward"] == (0.0 if status == "measured"), "Unexpected #{status}")
    assert(verify_once(root, identity, &method(:passing_verifier)) == first, "Resampled #{status}")
  end
end

Dir.mktmpdir do |root|
  result = verify_once(root, identity, &rejected_verifier(""))
  assert(result == { "status" => "technical_error" }, "Missing replay output accepted")
end

Dir.mktmpdir do |root|
  res = StorageSensitivity.recheck(root, identity, "patch", ["alpha", "beta", "gamma"], &method(:passing_verifier))
  assert(res == { "status" => "technical_error" }, "Incomplete inventory accepted")
end
puts "One-shot regrading, interruption, integrity and incomplete verifier checks passed"

require_relative "../analysis/storage_sensitivity/report"

zero = { status: "terminal", scored: true, reward: 0.0, solved: 0, policy_clean: true,
         policy_reward: 0.0, first_reward: 0.0, repeat_reward: nil, stability: nil }
grade = { "status" => "measured", "reward" => 0.75, "visible_exit" => 0, "checks" => { "a" => "pass" } }
adjusted = StorageSensitivity.outcome(zero.freeze, grade, nil)
assert(adjusted.values_at(:reward, :solved, :policy_reward) == [0.75, 1, 0.75], "Incorrect sensitivity reward")
assert(adjusted[:first_reward] == 0.0, "Overwrote original evidence")
ungraded = StorageSensitivity.outcome(zero, { "status" => "recurrence" }, nil)
assert(ungraded.values_at(:reward, :solved, :scored) == [nil, nil, false], "Recurrent failure awarded credit")
browser = zero.merge(stability: "disagreement", scored: false, solved: nil, reward: nil,
                     repeat_reward: 0.75, policy_clean: nil, policy_reward: nil)
assert(StorageSensitivity.outcome(browser, grade, grade)[:solved] == 1, "Missed independent browser agreement")
[grade.merge("checks" => { "a" => "fail" }), grade.merge("reward" => 0.0),
 grade.merge("visible_exit" => 1), nil, { "status" => "unknown" }].each do |audit|
  cell = StorageSensitivity.outcome(browser, grade, audit)
  assert(cell[:solved].nil? && cell[:reward].nil?, "Browser disagreement scored")
end
puts "Secondary scoring and independent browser confirmation passed"

example = (1..6).map do |m|
  original = zero.merge(task_id: "example", cell_id: "case#{m}", mode_number: m, run_index: 1,
                        scope: "main", series: "a", trial: "trial#{m}", model: "test", agent_seconds: 50)
  { primary: original, analysis: (m == 2 ? StorageSensitivity.outcome(original, grade, nil) : original),
    flag: m == 2 ? "eligible" : "other", recheck: (grade if m == 2) }
end
report = StorageSensitivity.report(example, ["example"])
assert(report[:primary][:stats][2][:passes] == 0, "Primary analysis contaminated")
assert(report[:sensitivity][:stats][2][:passes] == 1, "Missing supplemental success")
assert(report[:sensitivity][:contrasts][2][:delta] == 1.0 / 3, "Changed scheduled denominator")
assert(report[:counts][2][:eligible] == 1 && report[:counts][1][:eligible] == 0, "Wrong per-mode counts")
assert(StorageSensitivity.markdown(report).ascii_only?, "Unexpected non-English report")
ledger = CSV.parse(StorageSensitivity.ledger(example), headers: true)
assert(ledger["scope"].uniq == ["storage_sensitivity"] && ledger.size == 6, "Ambiguous supplemental CSV")
assert(ledger[1].values_at("primary_reward", "recheck_reward", "sensitivity_reward") == %w[0.0 0.75 0.75],
       "Lost first or supplemental measurement")
puts "Paired reports, original denominator and separate CSV passed"

require_relative "../analysis/storage_sensitivity"

def fixture(work)
  cells = (1..6).map do |n|
    { "task" => "example", "mode" => "mode#{n}", "mode_num" => n, "rep" => 1,
      "block_order" => n, "cell_id" => "r1__example__mode#{n}" }
  end
  inputs = { "series" => "fixture", "profile" => "profile", "tasks" => { "example" => "task" },
             "tests" => { "example" => %w[alpha beta] }, "browser_tasks" => [], "agy" => "test" }
  plan = { "model" => "synthetic", "inputs" => inputs, "cells" => cells, "total" => cells.size }
  runs = "#{work}/matrix-runs"
  File.write("#{work}/schedule.json.lock", "")
  cells.each do |c|
    n = c["mode_num"]
    attempt = "#{Results.cell_dir(runs, c)}/attempt-001"
    dir = "#{attempt}/synthetic/example#{n}"
    FileUtils.mkdir_p(dir)
    File.write("#{attempt}/attempt.json", JSON.generate(c.merge(action: "start", series: "fixture")))
    File.write("#{dir}/result.json", JSON.generate(trial: "example#{n}", task: "example", agent: c["mode"],
      model: "synthetic", task_digest: "task", profile_digest: "profile", reward: 0.0, duration: 5,
      outcome: { name: "completed", scored: true }, usage: { steps: 1 }))
    File.write("#{dir}/mode_meta.json", JSON.generate(models: ["synthetic"], cli_version: "test", task: "example",
      mode_number: n, mode_name: c["mode"], tampered_files: []))
    File.write("#{dir}/agent.patch", n == 6 ? "" : "diff --git a/card.rb b/card.rb\n")
    File.write("#{dir}/agent.result.json", "{}")
    File.write("#{dir}/critic.json", '{"status":"skipped_empty_diff"}') if n == 6
    File.write("#{dir}/evidence.json", '{"visible_exit":1}')
    File.write("#{dir}/verifier.log", n == 2 ? visible_log : "Other failure\n")
    File.write("#{attempt}/saved.json", JSON.generate(Series.receipt(dir, "example#{n}")))
    audit = Audit.static(File.binread("#{dir}/agent.patch"))
    File.write("#{dir}/audit.json", JSON.generate(audit.merge(status: "measured", trial: "example#{n}",
      patch_sha256: Digest::SHA256.file("#{dir}/agent.patch").hexdigest)))
  end
  Results.export(runs, "#{work}/runs.csv", plan)
  plan
end

def snapshot(root)
  Dir["#{root}/matrix-runs/**/*", "#{root}/runs*.csv"].select { |path| File.file?(path) }
    .to_h { |path| [path, Digest::SHA256.file(path).hexdigest] }
end

Dir.mktmpdir do |root|
  plan = fixture(root)
  before = snapshot(root)
  study = StorageSensitivity::Study.new(root, plan, task_order: ["example"])
  output = "#{root}/storage-sensitivity-v1"
  assert(study.run(execute: false) == { "other" => 5, "eligible" => 1 }, "Wrong selection")
  assert(!File.exist?(output), "Preview wrote results")
  study.run(execute: true) do |task, patch, &save|
    raise "Wrong submission" unless task == "example" && patch == "diff --git a/card.rb b/card.rb\n"
    passing_verifier("patch", &save)
  end
  report = JSON.parse(File.read("#{output}/summary.json"))
  assert(report.dig("sensitivity", "stats", "2", "passes") == 1, "Missing sensitivity result")
  assert(report.dig("primary", "stats", "2", "passes") == 0, "Changed primary result")
  study.run(execute: true) { raise "Unexpected replay" }
  assert(snapshot(root) == before, "Study changed primary files")
  File.open("#{root}/schedule.json.lock") do |lock|
    lock.flock(File::LOCK_EX)
    refuses("busy") { study.run(execute: true) }
  end
  File.open("#{root}/runs.csv", "a") { |f| f.puts("stale export") }
  refuses("export") { study.run(execute: true) }
end
puts "Read-only selection, private output, locking, resume and export consistency passed"

require "open3"
cli = File.expand_path("../analysis/storage_sensitivity.rb", __dir__)
usage, status = Open3.capture2e(RbConfig.ruby, cli, "--help")
assert(status.success? && usage.include?("--plan") && usage.include?("--run"), "Missing CLI help")
message, status = Open3.capture2e(RbConfig.ruby, cli, "--main")
assert(!status.success? && message.include?("Usage"), "Unexpected command accepted")
puts "Explicit offline command surface passed"

Dir.mktmpdir do |root|
  plan = fixture(root)
  refuses("task order") { StorageSensitivity::Study.new(root, plan).run(execute: false) }
end

Dir.mktmpdir do |root|
  plan = fixture(root)
  plan.fetch("inputs")["browser_tasks"] = ["example"]
  runs = "#{root}/matrix-runs"
  plan.fetch("cells").each do |cell|
    dir, data = Results.primary(runs, cell, plan)
    audit = Results.read("#{dir}/audit.json")
    repeat = if cell["mode_num"] == 2
      { status: "measured", reward: 0.75, visible_exit: 0, checks: { alpha: "pass", beta: "fail (allowed)" } }
    else
      { status: "measured", reward: 0.0, visible_exit: 1, checks: nil }
    end
    audit["repeat_grade"] = repeat
    audit["stability"] = cell["mode_num"] == 2 ? "disagreement" : "confirmed"
    audit["status"] = "unknown" if audit["stability"] == "disagreement"
    File.write("#{dir}/audit.json", JSON.generate(audit))
    File.write("#{dir}/repeat_grade.json", JSON.generate(audit.slice("trial", "patch_sha256", "repeat_grade")))
  end
  Results.export(runs, "#{root}/runs.csv", plan)
  study = StorageSensitivity::Study.new(root, plan, task_order: ["example"])
  before = snapshot(root)
  study.run(execute: true) { |_task, _patch, &record| passing_verifier("patch", &record) }
  assert(snapshot(root) == before, "Storage analysis changed a Selenium grade")
  csv = CSV.read("#{root}/storage-sensitivity-v1/cells.csv", headers: true)
  assert(csv[1].values_at("first_reward", "audit_reward", "primary_reward", "sensitivity_reward") ==
         ["0.0", "0.75", nil, "0.75"], "Lost audited browser disagreement")
  dir, = Results.primary(runs, plan["cells"][1], plan)
  stale = Results.read("#{dir}/repeat_grade.json").merge("trial" => "other")
  File.write("#{dir}/repeat_grade.json", JSON.generate(stale))
  refuses("Stale browser") { study.run(execute: false) }
end
puts "Browser audit disagreement preserved and stale checkpoint refused"

Dir.mktmpdir do |root|
  plan = fixture(root)
  study = StorageSensitivity::Study.new(root, plan, task_order: ["example"])
  refuses("Docker unavailable") do
    study.run(execute: true, preflight: ->(_name) { raise "Docker unavailable" })
  end
  assert(Dir["#{root}/storage-sensitivity-v1/*/reservation.json"].empty?, "Reserved before Docker was ready")
end
