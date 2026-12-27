# frozen_string_literal: true

require_relative "../analysis/required_checks"
require "tmpdir"

def refuses(message)
  yield
  raise "Expected rejection"
rescue RuntimeError => e
  raise unless e.message.include?(message)
end

def fixture(work)
  tests = %w[a b c bonus].sort
  schema = JSON.generate("test-digest" => { tests:, points: { bonus: 1 }, base_reward: 0.75 })
  path = "verification/schemas.json"
  FileUtils.mkdir_p("#{work}/bench-ready/verification")
  File.write("#{work}/bench-ready/#{path}", schema)
  bench = { path => Digest::SHA256.hexdigest(schema), "tasks/t/verification_test.rb" => "test-digest" }
  cells = (1..6).map do |m|
    { "cell_id" => "cell#{m}", "rep" => 1, "task" => "t", "mode" => "mode#{m}", "mode_num" => m }
  end
  { "model" => "model", "cells" => cells,
    "inputs" => { "series" => "fixture", "profile" => "profile", "agy" => "cli", "code" => {},
                  "bench" => bench, "tests" => { "t" => tests }, "tasks" => { "t" => "task" } } }
end

def attempt(root, cell, number, reward: nil, checks: nil)
  base = File.join(Results.cell_dir(root, cell), format("attempt-%03d", number))
  trial = "#{cell["cell_id"]}-#{number}"
  dir = "#{base}/model/#{trial}"
  FileUtils.mkdir_p(dir)
  File.write("#{base}/attempt.json", JSON.generate(cell.merge(series: "fixture", action: number == 1 ? "start" : "quota")))
  File.write("#{dir}/result.json", JSON.generate(trial:, model: "model", agent: cell["mode"], task: "t",
    profile_digest: "profile", task_digest: "task", usage: { steps: 1 }, reward:, outcome: { scored: !reward.nil? }))
  File.write("#{dir}/agent.patch", "example")
  File.write("#{dir}/agent.result.json", "{}")
  File.write("#{dir}/mode_meta.json", JSON.generate(models: ["model"], cli_version: "cli", task: "t",
    mode_name: cell["mode"], mode_number: cell["mode_num"], tampered_files: []))
  if checks
    evidence = { visible_exit: 0, hidden_exit: reward.zero? ? 1 : 0, checks: checks.size }
    points = checks[:bonus] == "error" ? {} : { bonus: 1 }
    failures = checks.reject { |_, s| ["pass", "fail (allowed)"].include?(s) }.keys
    File.write("#{dir}/checks.json", JSON.generate(checks:, failures:, grading: { base_reward: 0.75, points: }))
  elsif reward
    evidence = { visible_exit: 1 }
  end
  File.write("#{dir}/evidence.json", JSON.generate(evidence)) if evidence
  File.write("#{base}/saved.json", JSON.generate(Series.receipt(dir, trial)))
  dir
end

Dir.mktmpdir("required-checks") do |work|
  plan = fixture(work)
  cells = plan["cells"]
  runs = "#{work}/matrix-runs"
  attempt(runs, cells[0], 1)
  dir = attempt(runs, cells[0], 2, reward: 0.0, checks: { a: "pass", b: "fail", c: "pass", bonus: "pass" })
  attempt(runs, cells[1], 1, reward: 0.75, checks: { a: "pass", b: "pass", c: "pass", bonus: "fail (allowed)" })
  attempt(runs, cells[2], 1, reward: 0.0, checks: { a: "skip", b: "error", c: "fail", bonus: "error" })
  attempt(runs, cells[3], 1, reward: 0.0)
  attempt(runs, cells[4], 1)
  Results.export(runs, "#{work}/runs.csv", plan)
  before = Series.files(work, ["**/*"])
  rows = RequiredChecks.scan(work, plan)
  raise unless rows.map { |r| r[:state] } == %i[observed observed observed visible_failed ungraded pending]
  raise unless rows.map { |r| r[:required_checks_passed] } == [2.0 / 3, 1.0, 0.0, nil, nil, nil]
  raise unless rows.all? { |r| r[:required] == 3 } && rows.first[:trial] == "cell1-2"
  summary = RequiredChecks.render(rows)
  raise unless summary.include?("All modes | 55.56% | 1 | 3 | 1 | 1 | 1") && !summary.include?("Modes A")
  raise unless RequiredChecks.render(rows, "--pairs").include?("| 2 − 1 | +33.33 | 1 | 1/1 |")
  csv = CSV.parse(RequiredChecks.render(rows, "--csv"), headers: true)
  raise unless csv["passed"] == ["2", "3", "0", nil, nil, nil] && csv["required_checks_passed"].last(3) == [nil] * 3
  raise "Archive changed" unless Series.files(work, ["**/*"]) == before

  File.write("#{work}/schedule.json", JSON.generate(plan))
  refuses("registered High 02 schedule") { RequiredChecks.read(work) }
  export = File.read("#{work}/runs.csv")
  File.write("#{work}/runs.csv", export.sub("cell1-2", "cell1-1"))
  refuses("Wrong primary grade") { RequiredChecks.scan(work, plan) }
  File.write("#{work}/runs.csv", export.lines.drop(1).join)
  refuses("Incomplete or reordered export") { RequiredChecks.scan(work, plan) }
  File.write("#{work}/runs.csv", export)
  File.open("#{dir}/checks.json", "a") { |file| file << " " }
  refuses("changed receipt") { RequiredChecks.scan(work, plan) }
  attempt(runs, cells.first, 3, reward: 0.0)
  refuses("Duplicate scored results") { RequiredChecks.scan(work, plan) }
  File.write("#{work}/bench-ready/verification/schemas.json", "{}")
  refuses("Changed test schemas") { RequiredChecks.scan(work, plan) }
end

# Task x gains twice and y loses once. Equal task weight gives zero.
pairs = [["x", 1, 1, 0], ["x", 2, 1, 0], ["x", 3, nil, 0],
         ["y", 1, 0, 1], ["y", 2, 0, nil], ["y", 3, nil, nil]]
rows = pairs.flat_map do |task, rep, a, b|
  { 2 => a, 1 => b }.map do |mode, share|
    { task_id: task, run_index: rep, mode_number: mode, required_checks_passed: share }
  end
end
raise unless RequiredChecks.compare(rows, 2, 1) == {
  delta_pp: 0.0, tasks: 2, matched: 3, scheduled: 6, only_a: 1, only_b: 1, neither: 1
}
raise unless RequiredChecks.compare(rows.last(4), 2, 1)[:delta_pp].nil?
puts "Required checks, frozen inventory, missing suites, retries, integrity and paired task weights passed"
