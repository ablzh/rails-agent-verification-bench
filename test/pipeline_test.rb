#!/usr/bin/env ruby
# frozen_string_literal: true

require "csv"
require "tmpdir"
require "open3"
require "json"
require "fileutils"

def cli(*args, success: true)
  text, status = Open3.capture2e(RbConfig.ruby, *args)
  raise "Unexpected status #{status.exitstatus}: #{text[0, 400]}" unless success == status.success?
  text
end

Dir.mktmpdir do |tmp|
  plan = "#{tmp}/plan.json"
  root = "#{tmp}/runs"
  csv = "#{tmp}/runs.csv"
  args = ["bin/run_matrix", "--schedule", plan, "--runs-dir", root, "--csv", csv, "--no-quota-check"]
  %w[gemini-helium-xhigh gemini-helium-low].each do |wrong|
    cli(*args, "--dry-run", "--model", wrong, success: false)
    raise "Wrong model wrote a schedule" if File.exist?(plan)
  end
  cli(*args, "--dry-run")
  raise "Wrong default" unless JSON.parse(File.read(plan))["model"] == "gemini-helium-high"
  pilot = ["bin/run_matrix", "--pilot", "ft-card-reactions", "--output", "#{tmp}/pilot"]
  cli(*pilot, "--no-quota-check", "--dry-run")
  block = JSON.parse(File.read("#{tmp}/pilot/schedule.json"))
  raise "Default pilot effort changed" unless block["model"] == "gemini-helium-high"
  low = ["bin/run_matrix", "--pilot", "ft-card-reactions", "--output", "#{tmp}/low", "--no-quota-check", "--dry-run"]
  cli(*low, "--model", "gemini-helium-xhigh", success: false)
  cli(*low, "--model", "gemini-helium-low")
  cli(*low, success: false)
  raise "Pilot leaked into main plan" unless block["cells"].size == 6 &&
    block["cells"].map { |c| c["mode_num"] }.sort == (1..6).to_a &&
    block["cells"].all? { |c| c["task"] == "ft-card-reactions" && c["rep"] == 1 }
  cli(*pilot, "--no-quota-check", success: false)
  cli(*args, success: false)
  cells = JSON.parse(File.read(plan)).fetch("cells")
  raise "unbalanced" unless cells.size == 360 && cells.map { |c| c["cell_id"] }.uniq.size == 360
  cells.each do |cell|
    next if cell["task"] == "ft-kamal-deploy"
    dir = [root, "r#{cell["rep"]}", cell["task"], cell["mode"], "trial"].join("/")
    FileUtils.mkdir_p(dir)
    ungraded = cell["task"] == "ft-card-reactions" && cell["rep"] == 1 && cell["mode_num"] == 3
    result = { trial: cell["cell_id"], task: cell["task"], agent: cell["mode"], model: "gemini-helium-high",
               reward: ungraded ? nil : (cell["task"] == "ft-card-reactions" ? 0.7 : 1.0),
               outcome: { name: ungraded ? "verifier_error" : "completed", scored: !ungraded },
               phases: [{ name: "agent", duration: 100.0 * cell["mode_num"] }] }
    File.write("#{dir}/result.json", JSON.generate(result))
    next unless cell["mode_num"] == 3 && cell["task"] == "ft-card-reactions" && !ungraded
    FileUtils.mkdir_p("#{dir}/verify")
    snapshots = { first: "draft", final: "submitted" }
    File.write("#{dir}/phases.json", JSON.generate(snapshots))
    File.open("#{dir}/verify/events.jsonl", "w") do |log|
      snapshots.each do |stage, id|
        actual = { "a.rb" => { path: "./a.rb", strict: "True", untyped_usages: stage == :first ? 7 : 0 },
                   "b.rb" => { path: "./b.rb", strict: "Strict" } }
        actual["b.rb"][:untyped_usages] = 4 if stage == :first
        if cell["rep"] == 3
          stage == :first ? actual["b.rb"].clear : actual.delete("b.rb")
        end
        coverage = { applicable: 2, covered: 2, rbi: "fresh", actual: actual,
          levels: { "a.rb" => "true", "b.rb" => "strict" } }
        log.puts JSON.generate(snapshot_id: id, unchanged_during_check: true, checkers: [{ checker: "sorbet", coverage: }])
      end
    end
  end
  cli(*args, "--export-only")
  rows = CSV.read(csv, headers: true)
  metrics = %w[first_sorbet_untyped_usages final_sorbet_untyped_usages]
  raise "Missing or duplicate Sorbet columns" unless metrics.all? { |key| rows.headers.count(key) == 1 }
  rows.each do |row|
    complete = row["task_id"] == "ft-card-reactions" && row["mode_number"] == "3" && row["run_index"] == "2"
    raise "Wrong untyped usage totals" unless row.values_at(*metrics) == (complete ? %w[11 0] : [nil, nil])
  end
  first_export = File.binread(csv)
  cli(*args, "--export-only")
  raise "Export was not stable" unless first_export == File.binread(csv)
  raise "missing cells disappeared" unless rows.size == 360 && rows.count { |r| r["solved"].to_s.empty? } == 19
  raise "partial credit lost" unless rows.count { |r| r["solved"] == "1" && r["reward"] == "0.7" } == 17
  text = cli("bin/analyze", csv, "--draws", "100")
  raise text unless text.include?("57/60") && text.include?("54/60") && text.include?("56/60") && text.include?("2.00×")
  sensitivity = text.split("## Sensitivity analysis excluding the four Selenium tickets").last
  raise "Browser exclusion missing or wrong denominator" unless text.include?("## Primary analysis") &&
    sensitivity.include?("45/48") && sensitivity.include?("44/48") && sensitivity.include?("42/48") &&
    !sensitivity.include?("/60")
  raise "Non-English report" if text.match?(/\p{Cyrillic}/)
  cli(*args, "--dry-run", "--model", "other-model", success: false)
  cli(*args, "--dry-run", "--seed", "42", success: false)
  File.open(csv, "a") { |f| f << CSV.generate_line(rows[0].fields) }
  cli("bin/analyze", csv, success: false)
  puts "Pipeline tests passed"
end

Dir.mktmpdir do |tmp|
  dir = "#{tmp}/matrix-runs"
  Dir.mkdir(dir)
  model = "gemini-helium-high"
  usage = { steps: 1, input_tokens: 20, output_tokens: 5, cached_tokens: 12, thinking_tokens: 3 }
  record = { model:, trial: "sample", agent: "mode1-baseline", usage:, outcome: { scored: true } }
  native = { conversation_id: "s1", usage:, streams: [[{ event: "init", conversation_id: "s1" },
    { event: "result", result: { status: "SUCCESS", conversation_id: "s1" } }]],
    transcript: [{ type: "PLANNER_RESPONSE", model: }] }
  write = ->(name, data) { File.write("#{dir}/#{name}.json", JSON.generate(data)) }
  write.call("result", record)
  write.call("mode_meta", { thinking_tokens: 3 })
  write.call("agent.result", native)
  verify = ["analysis/verify_sessions.rb", dir]
  raise unless JSON.parse(cli(*verify)).fetch("model") == model
  %w[gemini-helium-low gemini-helium-xhigh].each do |other|
    write.call("result", record)
    write.call("agent.result", native.merge(transcript: [{ type: "PLANNER_RESPONSE", model: other }]))
    raise unless cli(*verify, success: false).include?("Wrong response model")
    write.call("result", record.merge(model: other))
    raise unless cli(*verify, success: false).include?("Unexpected model for this series")
  end
  puts "Main session checks reject wrong effort even when both records agree"
  write.call("result", record.merge(outcome: { scored: false, name: "agent_error" }))
  write.call("agent.result", native.merge(version: "1.6.4", subagents: { "child" => { transcript: native[:transcript] } }))
  info = JSON.parse(cli(*verify))
  raise unless info["scored"] == false && info["observed_responses"] == 2 && !info.key?("responses")
  write.call("agent.result", native.merge(version: "1.6.4", subagents: { "child" =>
    { transcript: [{ type: "PLANNER_RESPONSE", model: "other-model" }] } }))
  raise unless cli(*verify, success: false).include?("Wrong response model")
  write.call("agent.result", native.merge(version: "1.6.4", transcript: []))
  raise unless JSON.parse(cli(*verify))["observed_responses"].zero?
  puts "Interrupted sessions retain a separate count and enforce child models without duplicating the graded total"
end
