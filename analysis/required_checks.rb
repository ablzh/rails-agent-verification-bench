# frozen_string_literal: true

require "bundler/setup"
require_relative "../lib/series"

# High 02 Addendum 01. Read one atomic CSV export and only its graded submissions.
# No scheduler, lock, verifier, regrading or writes to the archive.
module RequiredChecks
  ROOT = File.expand_path("..", __dir__)
  WORK = "#{ROOT}/work/high-02"
  CONTRASTS = [[2, 1], [3, 1], [4, 1], [5, 1], [6, 1], [5, 4]].freeze
  module_function

  def read(work = WORK)
    registration = Results.read("#{ROOT}/docs/protocol-v1.0.json")
    bytes = File.binread("#{work}/schedule.json")
    expected = registration.fetch("private_artifact_sha256").fetch("work/high-02/schedule.json")
    raise "Expected the registered High 02 schedule" unless Digest::SHA256.hexdigest(bytes) == expected

    scan(work, JSON.parse(bytes))
  end

  def inventory(work, inputs)
    files = inputs.fetch("bench")
    path = "verification/schemas.json"
    bytes = File.binread("#{work}/bench-ready/#{path}")
    raise "Changed test schemas" unless Digest::SHA256.hexdigest(bytes) == files.fetch(path)

    schemas = JSON.parse(bytes)
    inputs.fetch("tests").to_h do |task, tests|
      # The registered digest of the test file is also the schema key.
      schema = schemas.fetch(files.fetch("tasks/#{task}/verification_test.rb"))
      optional = schema.fetch("points", {}).keys
      required = tests - optional
      raise "Invalid test inventory" unless tests == schema.fetch("tests").sort &&
        tests.uniq == tests && (optional - tests).empty? && required.any?
      [task, required]
    end
  end

  def scan(work, plan)
    inputs = plan.fetch("inputs")
    required = inventory(work, inputs)
    export = CSV.read("#{work}/runs.csv", headers: true)
    cells = plan.fetch("cells")
    raise "Incomplete or reordered export" unless export["cell_id"] == cells.map { |c| c.fetch("cell_id") }

    cells.zip(export).map do |cell, row|
      task, rep, mode = cell.values_at("task", "rep", "mode_num")
      identity = row.values_at("scope", "series", "model", "task_id", "run_index", "mode_number", "mode")
      expected = ["main", inputs.fetch("series"), plan.fetch("model"), task, rep.to_s, mode.to_s, cell.fetch("mode")]
      raise "Wrong export identity for #{cell["cell_id"]}" unless identity == expected
      names = required.fetch(task)
      state, passed = measure("#{work}/matrix-runs", plan, cell, row, names)
      { cell_id: cell.fetch("cell_id"), series: row["series"], task_id: task, run_index: rep, mode_number: mode,
        trial: row["trial"], execution_series: row["execution_series"], state:, passed:, required: names.size,
        required_checks_passed: passed&.fdiv(names.size) }
    end
  end

  def measure(runs, plan, cell, row, names)
    if row["scored"] == "false"
      state = row["trial"] ? "ungraded" : "missing"
      raise "Inconsistent unscored cell #{cell["cell_id"]}" unless row["status"] == state &&
        row.values_at("first_reward", "reward", "solved").all?(&:nil?)
      return [row["trial"] ? :ungraded : :pending, nil]
    end

    # Reuse the benchmark reader for grade, attribution, inventory and duplicate checks.
    dir, result = Results.primary(runs, cell, plan)
    reward = result["reward"]
    raise "Wrong primary grade for #{cell["cell_id"]}" unless row["scored"] == "true" && row["status"] == "terminal" &&
      result.dig("outcome", "scored") && result.fetch("trial") == row["trial"] &&
      row.values_at("first_reward", "reward", "solved") == [reward.to_s, reward.to_s, reward.positive? ? "1" : "0"]
    attempt = File.expand_path("../..", dir)
    raise "Wrong execution or changed receipt for #{cell["cell_id"]}" unless
      row["execution_series"] == QuotaContinuation.execution_series(plan, cell, File.basename(attempt)) &&
      Results.read("#{attempt}/saved.json") == Series.receipt(dir, result.fetch("trial"))

    evidence = Results.read("#{dir}/evidence.json")
    if evidence.fetch("visible_exit") == 1
      raise "Unexpected hidden evidence" if evidence.key?("hidden_exit") || File.exist?("#{dir}/checks.json")
      return [:visible_failed, nil]
    end
    report = Results.read("#{dir}/checks.json")
    statuses = report.fetch("checks")
    # An early test error can prevent an optional check from registering its points.
    # Only the frozen inventory determines the denominator.
    optional = report.fetch("grading", {}).fetch("points", {}).keys
    allowed = statuses.select { |_, status| status == "fail (allowed)" }.keys
    raise "Unexpected optional checks in #{dir}" unless ((optional | allowed) - (statuses.keys - names)).empty?
    [:observed, names.count { |name| statuses.fetch(name) == "pass" }]
  end

  def task_mean(by_task)
    return if by_task.empty?

    by_task.values.sum { |values| values.sum.fdiv(values.size) }.fdiv(by_task.size)
  end

  # Each task gets one vote, even when only one of three matched pairs is observed.
  def compare(rows, a, b)
    pairs = rows.group_by { |r| r.values_at(:task_id, :run_index) }
    differences = Hash.new { |hash, key| hash[key] = [] }
    only_a = only_b = neither = 0
    pairs.each do |(task, _), group|
      values = group.to_h { |r| r.values_at(:mode_number, :required_checks_passed) }
      x = values.fetch(a)
      y = values.fetch(b)
      if x && y
        differences[task] << x - y
      elsif x
        only_a += 1
      elsif y
        only_b += 1
      else
        neither += 1
      end
    end
    delta = task_mean(differences)
    { delta_pp: (100 * delta if delta), tasks: differences.size,
      matched: differences.values.sum(&:size), scheduled: pairs.size, only_a:, only_b:, neither: }
  end

  def render(rows, option = nil)
    if option == "--csv"
      return CSV.generate do |csv|
        csv << rows.first.keys
        rows.each { |r| csv << r.values }
      end
    end

    lines = ["## Exploratory share of required hidden checks passed", "",
             "| Scope | Mean | Tasks | Observed | Visible failure | Ungraded | Pending |",
             "|---|---:|---:|---:|---:|---:|---:|"]
    groups = option == "--pairs" ? rows.group_by { |r| r[:mode_number] }.sort : [["All modes", rows]]
    groups.each do |label, group|
      observed = group.select { |r| r[:state] == :observed }.group_by { |r| r[:task_id] }
      mean = task_mean(observed.transform_values { |rs| rs.map { |r| r[:required_checks_passed] } })
      share = mean ? format("%.2f%%", 100 * mean) : "—"
      counts = group.map { |r| r[:state] }.tally
      cells = %i[observed visible_failed ungraded pending].map { |state| counts.fetch(state, 0) }
      lines << "| #{[label, share, observed.size, *cells].join(" | ")} |"
    end
    lines.concat ["", "The mean gives equal weight to each task with an observed hidden suite."]
    if option == "--pairs"
      lines.concat ["", "Differences use pairs where both modes reached the hidden suite. Each matched task has equal weight.", "",
                    "| Modes A − B | Difference (pp) | Tasks | Pairs | Only A | Only B | Neither |",
                    "|---|---:|---:|---:|---:|---:|---:|"]
      CONTRASTS.each do |a, b|
        c = compare(rows, a, b)
        delta = c[:delta_pp] ? format("%+.2f", c[:delta_pp]) : "—"
        counts = c.values_at(:only_a, :only_b, :neither)
        lines << "| #{a} − #{b} | #{delta} | #{c[:tasks]} | #{c[:matched]}/#{c[:scheduled]} | #{counts.join(" | ")} |"
      end
    else
      lines.concat ["", "| Required passes | Cells |", "|---|---:|"]
      fractions = rows.filter_map { |r| r.values_at(:passed, :required) if r[:state] == :observed }
      fractions.tally.sort.each do |(n, d), count|
        lines << "| #{n}/#{d} | #{count} |"
      end
    end
    lines.join("\n") + "\n"
  end
end

if $PROGRAM_NAME == __FILE__
  usage = "Usage: bundle exec ruby analysis/required_checks.rb [--pairs | --csv]"
  if [%w[-h], %w[--help]].include?(ARGV)
    puts usage, "Print aggregate counts, matched comparisons (--pairs) or private cell data (--csv)."
    exit
  end
  abort usage unless ARGV.empty? || [%w[--pairs], %w[--csv]].include?(ARGV)
  print RequiredChecks.render(RequiredChecks.read, ARGV.first)
end
