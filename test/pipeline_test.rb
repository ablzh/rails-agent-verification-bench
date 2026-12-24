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
  cli(*args, "--dry-run")
  pilot = ["bin/run_matrix", "--pilot", "ft-card-reactions", "--output", "#{tmp}/pilot"]
  cli(*pilot, "--no-quota-check", "--dry-run")
  block = JSON.parse(File.read("#{tmp}/pilot/schedule.json"))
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
    result = { trial: cell["cell_id"], task: cell["task"], agent: cell["mode"], model: "gemini-helium-xhigh",
               reward: ungraded ? nil : (cell["task"] == "ft-card-reactions" ? 0.7 : 1.0),
               outcome: { name: ungraded ? "verifier_error" : "completed", scored: !ungraded },
               phases: [{ name: "agent", duration: 100.0 * cell["mode_num"] }] }
    File.write("#{dir}/result.json", JSON.generate(result))
  end
  cli(*args, "--export-only")
  rows = CSV.read(csv, headers: true)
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
