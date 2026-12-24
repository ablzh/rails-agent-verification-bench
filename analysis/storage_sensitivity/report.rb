# frozen_string_literal: true

require "csv"

module StorageSensitivity
  # Only eligible patches reach this point. They passed the protected-path
  # and tampering screens even when a provisional browser grade had no policy field.
  def self.outcome(primary, recheck, audit)
    confirmed = recheck["status"] == "measured"
    if primary[:stability]
      keys = %w[status visible_exit checks reward]
      confirmed &&= audit && audit.values_at(*keys) == recheck.values_at(*keys)
    end
    reward = recheck.fetch("reward") if confirmed
    primary.merge(status: confirmed ? "terminal" : "ungraded", scored: !!confirmed,
                  solved: (reward.positive? ? 1 : 0 if confirmed), reward: reward,
                  policy_clean: (true if confirmed), policy_reward: reward)
  end

  # Load the frozen calculations in an isolated namespace. The CLI and its
  # presentation code are never invoked.
  module Statistics
    load File.expand_path("../../bin/analyze", __dir__), self
    extend self

    def calculate(cells, field, tasks)
      csv = CSV.generate do |out|
        out << cells.first.fetch(field).keys
        cells.each { |cell| out << cell.fetch(field).values }
      end
      analyze(csv, expected: tasks)
    end
  end

  def self.report(cells, tasks)
    counts = (1..6).to_h do |mode|
      rows = cells.select { |cell| cell[:primary][:mode_number] == mode }
      flags = rows.map { |c| c[:flag] }.tally
      status = rows.filter_map { |c| c.dig(:recheck, "status") }.tally
      [mode, { scheduled: rows.size, signatures: flags["eligible"].to_i + flags["excluded"].to_i,
               excluded: flags["excluded"].to_i, unverified: flags["unverified"].to_i,
               eligible: flags["eligible"].to_i, rechecks: status,
               unresolved: rows.count { |c| c[:recheck] && !c[:analysis][:scored] },
               changed: rows.count { |c| c[:primary][:reward] != c[:analysis][:reward] } }]
    end
    { counts: counts, primary: Statistics.calculate(cells, :primary, tasks),
      sensitivity: Statistics.calculate(cells, :analysis, tasks) }
  end

  def self.ledger(cells)
    CSV.generate do |out|
      out << %w[scope cell_id task_id mode_number run_index trial first_reward audit_reward primary_stability
                primary_reward selection recheck_status recheck_reward sensitivity_reward sensitivity_solved]
      cells.each do |entry|
        row = entry.fetch(:primary)
        out << ["storage_sensitivity", *row.values_at(:cell_id, :task_id, :mode_number, :run_index, :trial,
                :first_reward, :repeat_reward, :stability, :reward), entry[:flag], entry.dig(:recheck, "status"),
                entry.dig(:recheck, "reward"), *entry[:analysis].values_at(:reward, :solved)]
      end
    end
  end

  def self.markdown(report)
    lines = ["# Storage cursor sensitivity analysis", "",
             "Primary results remain authoritative. Differences in success rates are in percentage points.",
             "", "| Mode | Scheduled | Signatures | Excluded | Rechecks | Unresolved | Primary solved | Sensitivity solved | Change |",
             "|---|---:|---:|---:|---:|---:|---:|---:|---:|"]
    report[:counts].each do |mode, counts|
      before, after = report.values_at(:primary, :sensitivity).map { |s| s[:stats].fetch(mode) }
      change = format("%+.2f", (after[:pass_rate] - before[:pass_rate]) * 100)
      fields = [Statistics::MODES.fetch(mode), *counts.values_at(:scheduled, :signatures, :excluded, :eligible, :unresolved),
                before[:passes], after[:passes], change]
      lines << "| #{fields.join(' | ')} |"
    end
    lines += ["", "| Compared with baseline | Primary difference | Sensitivity difference | Primary Holm p | Sensitivity Holm p |",
              "|---|---:|---:|---:|---:|"]
    (2..6).each do |mode|
      a, b = report.values_at(:primary, :sensitivity).map { |s| s[:contrasts].fetch(mode) }
      lines << format("| %s | %+.2f | %+.2f | %.5f | %.5f |", Statistics::MODES.fetch(mode),
                      100 * a[:delta], 100 * b[:delta], a[:holm_p], b[:holm_p])
    end
    lines.join("\n") + "\n"
  end
end
