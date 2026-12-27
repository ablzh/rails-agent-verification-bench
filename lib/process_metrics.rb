# frozen_string_literal: true

require "time"
require "digest"
require_relative "delivery"

# The session log can demonstrate a call or an observation. It cannot
# establish intent, attention to a message, or a causal effect of a warning.
module ProcessMetrics
  module_function

  TOOLS = %w[database_consistency archspec rubocop_rails brakeman sorbet].freeze

  def timestamp(value)
    case value
    when Numeric then value > 100_000_000_000 ? value / 1000.0 : value
    when String then Time.iso8601(value).to_f
    end
  rescue ArgumentError
    nil
  end

  def union_duration(rows)
    finish = 0
    spans = rows.filter_map do |row|
      start = timestamp(row["started_at"])
      stop = timestamp(row["timestamp"])
      [start, stop] if start && stop && stop >= start
    end
    return if spans.size != rows.size
    spans.sort.sum do |start, stop|
      delta = [stop - [start, finish].max, 0].max
      finish = [finish, stop].max
      delta
    end.round(3)
  end

  def calls(raw)
    Delivery.sessions(raw).flat_map do |session, record|
      record.fetch("transcript").each_with_index.flat_map do |row, i|
        next [] unless row["type"] == "PLANNER_RESPONSE"
        Array(row["tool_calls"]).map.with_index do |call, n|
          reply = record["transcript"][i + n + 1]
          args = call["args"].is_a?(Hash) ? call["args"] : {}
          { session:, index: i, tool: call["name"], step: row["step_index"], at: row["created_at"],
            observed: reply && reply["type"] == "GENERIC" && reply["status"] == "DONE",
            path: args["Path"] || args["TargetFile"], command: args["CommandLine"] || args["command"] }
        end
      end
    end
  end

  def before_submission(raw, phases)
    prefixes = phases.dig("initial", "transcripts")
    calls(raw).filter_map do |call|
      next if prefixes && call[:index] >= prefixes.dig(call[:session], 0).to_i
      next unless call[:observed] && call[:tool] == "run_command"
      tool = call[:command].to_s[%r{(?:\A|[;&|\s])(?:\./)?bin/(rubocop|brakeman)(?=\s|[;&|]|\z)}, 1]
      call.slice(:session, :step, :at).merge(tool:) if tool
    end
  end

  def review(raw, patch)
    changed = patch.scan(/^diff --git a\/(.+?) b\/(.+)$/).flatten
    calls(raw).map do |call|
      type = case call[:tool]
      when "read_file", "view_file"
        path = call[:path]
        if path
          relative = File.expand_path(path, "/app").delete_prefix("/app/")
          changed.include?(relative) ? "read_changed_file" : "read_other_file"
        end
      when /search|grep|find/ then "search"
      when "run_command"
        case call[:command].to_s
        when %r{\bbin/rails\s+test\b} then "visible_tests"
        when /\bgit\s+diff\b/ then "diff"
        when /\b(?:rg|grep|find)\b/ then "search"
        else "other_command"
        end
      end
      call.slice(:session, :step, :at, :tool, :observed).merge(kind: type || "unclassified")
    end
  end

  def delivery_time(receipts, phases)
    first = timestamp(phases["first_at"])
    receipts.each do |row|
      row.fetch("receipts").each do |receipt|
        at = timestamp(receipt["at"])
        # A recorded transcript prefix is stronger evidence than timestamps
        # rounded to seconds, particularly around the first handoff.
        prefixes = phases.dig("initial", "transcripts")
        if prefixes && receipt["index"]
          receipt["before_first"] = receipt["index"] < prefixes.dig(receipt["session"], 0).to_i
        elsif first && at && first.floor != at.floor
          receipt["before_first"] = at < first
        end
      end
    end
    receipts
  end

  # With --track-untyped=everywhere, Sorbet omits a zero counter. Files
  # below typed: true can omit it too. Require a complete, checked file table.
  def untyped_usages(scope)
    levels, files = scope.values_at("levels", "actual")
    return unless levels.is_a?(Hash) && !levels.empty? && files.is_a?(Hash)
    return unless scope["rbi"] == "fresh" && scope["applicable"] == levels.size &&
      scope["covered"] == levels.size && files.size == levels.size

    levels.keys.sum do |path|
      row = files[path]
      return unless row.is_a?(Hash) && row["path"].to_s.delete_prefix("./") == path &&
        %w[True Strict Strong].include?(row["strict"])
      count = row.fetch("untyped_usages", 0)
      return unless count.is_a?(Integer) && count >= 0
      count
    end
  end

  # A later turn is an opportunity. A byte difference measures the whole
  # solution once, even when a report contained many warnings.
  def patch_change(number, phases, verify, delivery, dir)
    return "not_applicable" unless (3..5).cover?(number)
    return "not_applicable" if %w[clean incomplete no_time no_submission check_timeout].include?(phases["reason"])
    return "unknown" unless phases["reason"] == "findings" && phases["revision"] && phases["delivered"] == true
    solver = phases.dig("initial", "id")
    first = verify.find { |e| e["snapshot_id"] == phases["first"] && e["phase"] == "first" }
    offset = phases["revision_start"]
    return "unknown" unless dir && solver && offset.is_a?(Integer) && first && first["unchanged_during_check"] &&
      first["patch_sha256"] == phases["first_sha256"]
    items = delivery.select { |r| r["phase"] == "first" }
    expected = Feedback.rows(first).map { |row| row.except("text") }
    return "unknown" if expected.empty? || items.map { |r| r.slice("id", "checker", "number", "finding") } != expected
    receipts = items.map do |r|
      receipt = r["receipts"].first
      return "unknown" unless r["receipts"].one? && receipt["channel"] == "USER_INPUT" &&
        receipt["session"] == solver && receipt["index"].is_a?(Integer) && receipt["index"] >= offset
      receipt.values_at("index", "later_model_turn")
    end.uniq
    return "unknown" unless receipts.one? && [true, false].include?(receipts.first.last)
    return "not_applicable" unless receipts.first.last
    hashes = %w[first final].map do |stage|
      path = File.join(dir, "#{stage}.patch")
      return "unknown" unless File.file?(path) && !File.symlink?(path)
      sha = Digest::SHA256.file(path).hexdigest
      return "unknown" unless sha == phases["#{stage}_sha256"]
      sha
    end
    hashes.first == hashes.last ? "no_final_difference" : "changed"
  end

  def columns(audit, hooks, verify, phases, delivery, meta, dir: nil, number: meta["mode_number"])
    valid = delivery.select { |item| item["receipts"].any? }
    reports = hooks.select { |e| e["checkers"] }
    times = Array(phases["intervals"]).to_h { |r| [r["phase"], r["duration_s"]] }
    results = {
      revision_patch_change: patch_change(number, phases, verify, delivery, dir),
      submission_reason: phases["reason"], revision_status: phases["revision"], elapsed_budget_s: phases["elapsed_s"],
      solve_s: times["agent"], first_check_s: times["first_check"], final_check_s: times["final_check"],
      review_setup_s: times["review_setup"], review_s: times["critic"], revision_s: times["revision"],
      manual_checks: verify.count { |r| r["phase"] == "manual" }, hook_runs: reports.size,
      hook_wait_s: union_duration(reports), hook_tool_s: reports.sum { |r| r["checkers"].sum { |c| c["duration_s"].to_f } }.round(3),
      hook_skips: hooks.count { |e| e["event"] == "diagnostic_skipped" },
      blocked_writes: meta["blocked_writes"], diagnostic_receipts: valid.size,
      receipts_without_later_turn: valid.count { |r| r["receipts"].all? { |m| m["later_model_turn"] == false } },
      other_diagnostic_observations: delivery.sum { |r| Array(r["other_observations"]).size },
      receipts_before_first: valid.count { |r| r["receipts"].any? { |m| m["before_first"] } },
      receipt_time_unknown: valid.count { |r| r["receipts"].none? { |m| m.key?("before_first") } },
      known_thinking_tokens: meta["known_thinking_tokens"], missing_thinking_sessions: meta["missing_thinking_sessions"],
      skill_guides_installed: meta["installed_skills"]&.size, visible_first_exit: audit.dig("first_visible", "visible_exit"),
      native_checks_before_submission: Array(meta["native_checks"]).size
    }
    (TOOLS + ["all"]).each do |name|
      %w[first final].each do |stage|
        %w[state count reason].each do |metric|
          results["#{stage}_#{name}_#{metric}"] = audit.dig("submissions", stage, name, metric)
        end
      end
      next if name == "all"
      planned = hooks.select { |e| e["event"] == "hook_planned" && e["selected"].include?(name) }
      measured = reports.flat_map { |e| e["checkers"] }.select { |c| c["checker"] == name }
      results["#{name}_available"] = number && (name == "sorbet" ? number == 3 : [4, 5].include?(number))
      results["#{name}_planned"] = planned.size
      results["#{name}_started"] = hooks.count { |e| e["event"] == "hook_started" && e["checker"] == name }
      results["#{name}_deferred"] = hooks.count { |e| e["event"] == "hook_planned" && Array(e["deferred"]).include?(name) }
      results["#{name}_completed"] = measured.count { |r| !r["error"] }
      results["#{name}_errors"] = measured.count { |r| r["error"] }
      results["#{name}_missed"] = hooks.count { |e| e["event"] == "hook_missed" && e["selected"].include?(name) } +
        (planned.map { |e| e["diag_id"] } - reports.map { |e| e["diag_id"] }).size
      items = delivery.select { |row| row["checker"] == name }
      results["#{name}_sent"] = items.count { |row| Array(row["intended"]).any? }
      results["#{name}_received"] = items.count { |row| row["receipts"].any? }
      results["#{name}_early_received"] = items.count { |row| row["receipts"].any? { |m| m["before_first"] } }
      results["#{name}_with_later_turn"] = items.count { |row| row["receipts"].any? { |m| m["later_model_turn"] } }
    end
    %w[first final].each do |stage|
      event = phases[stage] && verify.find { |r| r["snapshot_id"] == phases[stage] }
      checker = event&.fetch("checkers")&.find { |c| c["checker"] == "sorbet" }
      scope = checker&.fetch("coverage", nil) || {}
      %w[applicable changed_rb_files source_typed_applicable covered excluded prior_signatures signatures untyped unsafe rbi].each do |name|
        results["#{stage}_sorbet_#{name}"] = scope[name]
      end
      # All modes share the same CSV header, including pending cells.
      results["#{stage}_sorbet_untyped_usages"] = if checker && !checker["error"] && event["unchanged_during_check"]
        untyped_usages(scope)
      end
    end
    results
  end
end
