# frozen_string_literal: true

require_relative "reviewer"

module BlindReview
  class Batch
    def status
      roles.to_h do |role|
        assigned = index.fetch("rows").select { |row| row.fetch("assigned").include?(role) }
        states = assigned.map do |row|
          job = row["cases"][role]
          next row.fetch("excluded") unless job
          packet(job)
          result(job)&.dig("report", "status") || (File.exist?("#{report_path(job)}.started") ? "interrupted" : "pending")
        end
        [role, states.tally]
      end
    end

    def decision_path(id, number)
      "#{root}/decisions/#{id}-#{number}.json"
    end

    # A judgment refers to one numbered finding in one exact report. Matching
    # causes use the same slug throughout the task, across all three reviewers.
    def decide(id, number, verdict, cause, evidence)
      job = roles.flat_map { |role| jobs(role) }.find { |entry| entry["id"] == id }
      raise "Unknown case or finding" unless job && number.positive? &&
        result(job).fetch("report").fetch("findings").size >= number
      raise "Unknown verdict" unless %w[confirmed risk observation false_positive unresolved].include?(verdict)
      raise "Use a stable cause slug" unless cause.match?(/\A[a-z][a-z0-9_-]{1,79}\z/)
      raise "Evidence required" unless evidence.is_a?(String) && !evidence.strip.empty?
      BlindReview.write(decision_path(id, number), { "report_sha256" => BlindReview.digest(report_path(job)),
        "verdict" => verdict, "cause" => cause, "evidence" => evidence })
    end

    def assessment(job)
      entry = result(job)
      receipt = "#{report_path(job)}.receipt"
      measurements = File.file?(receipt) ? BlindReview.read(receipt).slice("model", "usage", "seconds", "harness", "version", "quota") : {}
      return measurements.merge("status" => File.exist?("#{report_path(job)}.started") ? "interrupted" : "pending") unless entry
      report = entry.fetch("report")
      statuses = report.fetch("findings").each_index.map do |i|
        path = decision_path(job.fetch("id"), i + 1)
        next { "verdict" => "unresolved" } unless File.file?(path)
        decision = BlindReview.read(path)
        raise "Report changed after judgment" unless decision.fetch("report_sha256") == BlindReview.digest(report_path(job))
        decision
      end
      report.slice("status", "possible_unmasking").merge(measurements).merge(
        "candidates" => statuses.size, "decisions" => statuses.map { |s| s.fetch("verdict") }.tally,
        "confirmed_causes" => statuses.select { |s| s["verdict"] == "confirmed" }.map { |s| s.fetch("cause") }.uniq)
    end

    def agreement(role)
      pairs = index.fetch("rows").filter_map do |row|
        next unless row.dig("cases", role)
        reports = ["primary", role].map { |key| result(row["cases"].fetch(key))&.fetch("report") }
        next unless reports.all? { |report| report && report["status"] == "reviewed" }
        reports.map { |r| r["findings"].select { |f| f["kind"] == "defect" }.map { |f| f["category"] }.uniq }
      end
      categories = SCHEMA.dig("properties", "findings", "items", "properties", "category", "enum")
      categories.to_h do |category|
        votes = pairs.map { |pair| pair.map { |labels| labels.include?(category) } }
        n = votes.size
        stats = { "pairs" => n }
        if n.positive?
          agreed = votes.count { |a, b| a == b }
          left, right = votes.transpose.map { |column| column.count(true) }
          expected = left * right + (n - left) * (n - right)
          kappa = (n * agreed - expected).fdiv(n * n - expected) unless expected == n * n
          stats.merge!("agreement" => agreed.fdiv(n), "primary_positive" => left, "other_positive" => right, "kappa" => kappa)
        end
        [category, stats]
      end
    end

    def summary
      rows = index.fetch("rows").map do |row|
        row.except("cases").merge("reviews" => row.fetch("cases").transform_values { |job| assessment(job) })
      end
      # Propose the same independently verified scenario for every cell of
      # the task. Never execute model-supplied commands or change benchmark grades.
      checks = rows.group_by { |row| row["task"] }.flat_map do |task, group|
        causes = group.flat_map { |row| row["reviews"].values.flat_map { |r| Array(r["confirmed_causes"]) } }
        causes.uniq.sort.map { |cause| { "task" => task, "cause" => cause, "targets" => group.map { |row| row["cell_id"] } } }
      end
      index.except("rows").merge("status" => status, "rows" => rows, "checks" => checks,
        "agreement" => (roles - ["primary"]).to_h { |role| [role, agreement(role)] })
    end
  end
end
