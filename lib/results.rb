# frozen_string_literal: true

require "csv"
require "digest"
require "fileutils"
require "json"
require_relative "process_metrics"
require_relative "quota_continuation"

# One row per scheduled cell, including a missing measurement. Individual attempts
# remain in immutable, sequentially numbered subdirectories.
module Results
  module_function

  def cell_dir(root, cell)
    File.join(root, "r#{cell.fetch("rep")}", cell.fetch("task"), cell.fetch("mode"))
  end

  def read(path)
    File.file?(path) ? JSON.parse(File.read(path)) : {}
  end

  def events(path)
    File.file?(path) ? File.foreach(path).reject { |line| line.strip.empty? }.map { |line| JSON.parse(line) } : []
  end

  def validate!(dir, cell, data, plan)
    meta = read("#{dir}/mode_meta.json")
    evidence = read("#{dir}/evidence.json")
    inputs = plan.fetch("inputs")
    raise "Unexpected model or version in #{dir}" unless meta["models"] == [plan.fetch("model")] && meta["cli_version"] == inputs["agy"]
    raise "Incomplete trial #{dir}" unless meta.values_at("task", "mode_name", "mode_number") == cell.values_at("task", "mode", "mode_num") &&
      data["trial"] == File.basename(dir) && data.dig("usage", "steps").to_i.positive? && meta["tampered_files"].is_a?(Array) &&
      File.file?("#{dir}/agent.patch") && File.file?("#{dir}/agent.result.json")
    raise "Incomplete grade #{dir}" unless [0, 1].include?(evidence["visible_exit"]) && !evidence["error"]
    reward = 0.0
    if evidence["visible_exit"].zero?
      expected = inputs.fetch("tests").fetch(cell["task"])
      report = read("#{dir}/checks.json")
      statuses = report["checks"]
      raise "Incomplete checks #{dir}" unless [0, 1].include?(evidence["hidden_exit"]) &&
        evidence["checks"] == expected.length && statuses&.keys&.sort == expected &&
        (statuses.values - ["pass", "fail", "fail (allowed)", "error", "skip"]).empty?
      if evidence["hidden_exit"].zero? && Array(report["failures"]).empty?
        grade = report.fetch("grading")
        reward = Lemans::Trial::Verifier.reward_from(1.0, statuses, base_reward: grade["base_reward"], points: grade.fetch("points", {}))
      end
    end
    raise "Inconsistent reward #{dir}" unless data["reward"] == reward
    review = cell["mode_num"] == 6 ? read("#{dir}/critic.json") : {}
    if inputs.dig("code", "lib/submission.rb")
      require_relative "series" unless defined?(Series)
      evidence = SessionEvidence.verify_phases!(dir, cell["mode_num"], plan.fetch("model"))
      timeouts = []
      timeouts << "solver" if evidence["solver"] == "agent_timeout"
      timeouts << "critic" if review["status"] == "review_timeout"
      timeouts << "revision" if evidence["revision"] == "agent_timeout"
      # SessionEvidence authenticated the exact pre-amendment receipt.
      # Its ambiguous decision remains immutable on the grading copy.
      historical = review["status"] == "skipped_initial_error" && evidence["solver"] == "agent_timeout"
      verify_timeout_checks!(dir, timeouts, require_timer: QuotaContinuation.registered?(plan)) unless historical || timeouts.empty?
      return
    end
    # Older frozen series used a tool-free critic and no submission cycle.
    if inputs.dig("code", "lib/timeout_quota.rb")
      phases = []
      phases << "solver" if review["initial_status"] == "agent_timeout" ||
        (data.dig("outcome", "name") == "agent_timeout" && review["status"] != "revision_triggered")
      phases << "revision" if review["status"] == "revision_triggered" && data.dig("outcome", "name") == "agent_timeout"
      verify_timeout_checks!(dir, phases) unless phases.empty?
    end
    if cell["mode_num"] == 6
      return if review["status"] == "skipped_empty_diff" && File.zero?("#{dir}/agent.patch")
      raise "Incomplete critic evidence" unless %w[revision_triggered completed_approved].include?(review["status"]) &&
        review["complete_prompt"] && review["tool_calls"] == 0 && review["models"] == [plan["model"]] &&
        review["cli_version"] == inputs["agy"] && review.dig("usage", "steps").to_i.positive? &&
        File.file?("#{dir}/critic_initial.patch") && File.file?("#{dir}/critic_session.json")
    end
  end

  def verify_timeout_checks!(dir, phases, require_timer: false)
    file = File.join(dir, "timeout_quota.json")
    receipt = read(File.expand_path("../../saved.json", dir))
    checks = read(file)
    raise "Missing or changed timeout evidence #{dir}" unless checks.is_a?(Array) &&
      checks.map { |check| check["phase"] } == phases && checks.all? { |check| check["decision"] == "ordinary" } &&
      receipt["timeout_quota_sha256"] == Digest::SHA256.file(file).hexdigest
    checks.each do |check|
      next unless require_timer || check.key?("timer")
      rule = VerificationModes::TimeoutQuota
      checked = Time.iso8601(check.fetch("checked_at"))
      raise "Missing deadline evidence" unless check["exit_code"] == 124 && check["trigger"] == "timeout" &&
        rule.fired?(check["timer"]&.transform_keys(&:to_sym)) && check["signal"] == "none" && !check["probe_error"] &&
        Time.iso8601(check.fetch("probe_started_at")) <= checked && check["preflight"] == read("#{dir}/preflight.json") &&
        rule.decision(:none, check["preflight"].map { |w| w.transform_keys(&:to_sym) },
          check["windows"].map { |w| w.transform_keys(&:to_sym) }, checked, timeout: true) == :ordinary
    end
  end

  def attempt_row(cell, attempt, metadata, result)
    action = metadata["action"]
    usage = action == "reverify" ? {} : result.fetch("usage", {})
    resources = action == "reverify" ? {} : read(File.join(attempt, result["model"], result["trial"], "resources.json"))
    [cell["cell_id"], File.basename(attempt), action, result["trial"], result.dig("outcome", "name") || "interrupted",
     result.dig("outcome", "scored"), *usage.values_at("input_tokens", "output_tokens", "cached_tokens", "steps"), result["duration"],
     metadata["series"], *resources.values_at("thinking_tokens", "known_thinking_tokens", "missing_thinking_sessions")]
  end

  def export_attempts(root, csv, plan, cached = nil)
    path = csv.delete_suffix(".csv") + "-attempts.csv"
    CSV.open("#{path}.tmp", "w") do |out|
      out << %w[cell_id attempt action trial outcome scored input_tokens output_tokens cached_tokens steps duration_s execution_series thinking_tokens known_thinking_tokens missing_thinking_sessions]
      plan["cells"].each do |cell|
        if cached
          cached.fetch(cell["cell_id"]).each { |row| out << row }
          next
        end
        Dir.glob(File.join(cell_dir(root, cell), "attempt-*")).sort.each do |attempt|
          metadata = read("#{attempt}/attempt.json")
          r = read(Dir.glob("#{attempt}/*/*/result.json").first || "")
          out << attempt_row(cell, attempt, metadata, r)
        end
      end
    end
    File.rename("#{path}.tmp", path)
  end

  def records(root, cell, plan)
    paths = Dir.glob(File.join(cell_dir(root, cell), "**", "result.json")).sort
    paths.map do |path|
      data = JSON.parse(File.read(path))
      raise "Wrong task, agent or model: #{path}" unless data.values_at("task", "agent", "model") ==
        [cell["task"], cell["mode"], plan["model"]]
      if (frozen = plan["inputs"])
        validate!(File.dirname(path), cell, data, plan) if data.dig("outcome", "scored")
        raise "Bench digest mismatch: #{path}" unless data["profile_digest"] == frozen["profile"] &&
          data["task_digest"] == frozen.fetch("tasks").fetch(cell["task"])
        base = File.expand_path("../..", File.dirname(path))
        attempt = read("#{base}/attempt.json")
        expected = QuotaContinuation.execution_series(plan, cell, File.basename(base))
        raise "Attempt does not belong to this series: #{path}" unless attempt["series"] == expected &&
          cell.all? { |key, value| attempt[key] == value }
      end
      [File.dirname(path), data]
    end
  end

  def primary(root, cell, plan)
    records = records(root, cell, plan)
    scored = records.select { |_, r| r.dig("outcome", "scored") == true }
    raise "Duplicate scored results for #{cell["cell_id"]}" if scored.size > 1
    scored.first || records.last || [nil, {}]
  end

  def row(root, cell, plan, record = nil)
    dir, result = record || primary(root, cell, plan)
    meta = dir ? read("#{dir}/mode_meta.json") : {}
    audit = dir ? read("#{dir}/audit.json") : {}
    critic = dir ? read("#{dir}/critic.json") : {}
    verify = dir ? events("#{dir}/verify/events.jsonl") : []
    hooks = dir ? events("#{dir}/hooks/events.jsonl") : []
    timing = dir ? read("#{dir}/phases.json") : {}
    delivery = dir && File.file?("#{dir}/delivery.json") ? read("#{dir}/delivery.json") : []
    early = delivery.select { |row| row["phase"] == "hook" }
    scored = result.dig("outcome", "scored") == true
    if scored && critic["status"] == "skipped_initial_error" && result.dig("outcome", "name") == "agent_timeout"
      critic = critic.merge("status" => "no_review_time")
    end
    reward = result["reward"] if scored
    raise "Invalid score for #{cell["cell_id"]}" if scored && !(Numeric === reward && reward.between?(0, 1))
    solved = reward.positive? ? 1 : 0 if scored
    if plan["inputs"] && !audit.empty? && audit["protected_files"]
      raise "Stale audit for #{dir}" unless audit["trial"] == result["trial"] && audit["patch_sha256"] == Digest::SHA256.file("#{dir}/agent.patch").hexdigest
    end
    policy = if scored && meta.key?("tampered_files") && audit.key?("protected_files")
      meta["tampered_files"].empty? && audit["protected_files"].empty?
    end
    phases = Array(result["phases"]).to_h { |p| p.values_at("name", "duration") }
    usage = result["usage"] || {}
    coverage = meta["sorbet_coverage"] || {}
    execution = QuotaContinuation.execution_series(plan, cell, File.basename(File.expand_path("../..", dir))) if dir
    {
      cell_id: cell["cell_id"], scope: plan["pilot"] ? "pilot" : "main", series: plan.dig("inputs", "series"),
      task_id: cell["task"], mode_number: cell["mode_num"], run_index: cell["rep"],
      mode: cell["mode"], block_order: cell["block_order"], trial: result["trial"], model: plan["model"],
      status: scored ? "terminal" : (dir ? "ungraded" : "missing"), outcome_name: result.dig("outcome", "name"),
      first_reward: reward,
      scored:, solved:, reward:, policy_clean: policy, policy_reward: (policy ? reward : 0.0 unless policy.nil?),
      duration_s: result["duration"], agent_seconds: timing["elapsed_s"] || phases["agent"], verifier_time_s: phases["verifier"],
      steps: usage["steps"], input_tokens: usage["input_tokens"], output_tokens: usage["output_tokens"],
      cached_tokens: usage["cached_tokens"], thinking_tokens: meta["thinking_tokens"],
      estimated_cost_usd: usage["estimated_cost_usd"], billed_cost_usd: usage["billed_cost_usd"],
      tampered_files: meta["tampered_files"]&.join(";"), skills_read_count: meta["skills_read"]&.size,
      sorbet_changed_rb: coverage["changed_rb_files"], sorbet_typed_rb: coverage["typed_true_or_above"],
      sorbet_excluded_rb: coverage["excluded"], edited_after_verify: meta["edited_after_verify"],
      verify_runs: (verify.size if dir), verify_seconds: (verify.sum { |e| Array(e["checkers"]).sum { |r| r["duration_s"].to_f } } if dir),
      hook_findings: (early.size if dir),
      hook_delivered: (early.count { |item| item["receipts"].any? } if dir), hook_blocked: (hooks.count { |e| e["event"] == "write_blocked" } if dir),
      critic_verdict: critic["verdict"], critic_status: critic["status"], critic_initial_reward: audit["critic_initial_reward"],
      audit_status: audit["status"], audit_new_findings: audit["total_new_findings"],
      test_weakened_flags: audit["test_weakened_flags"]&.size, silencing_flags: audit["silencing_flags"]&.size,
      execution_series: execution, **ProcessMetrics.columns(audit, hooks, verify, timing, delivery, meta, dir:, number: cell["mode_num"])
    }
  end

  def export(root, file, plan)
    rows = plan.fetch("cells").map { |cell| row(root, cell, plan) }
    write_csv(root, file, plan, rows)
    puts "Exported #{rows.size} planned cells (#{rows.count { |r| r[:scored] }} scored)"
  end

  def write_csv(root, file, plan, rows, attempts = nil)
    FileUtils.mkdir_p(File.dirname(file))
    CSV.open("#{file}.tmp", "w") do |csv|
      csv << rows.first.keys
      rows.each do |row|
        raise "Inconsistent export fields" unless row.keys == rows.first.keys
        csv << row.values
      end
    end
    File.rename("#{file}.tmp", file)
    export_attempts(root, file, plan, attempts) if plan["inputs"]
  end
end
