# frozen_string_literal: true

require_relative "delivery"
require "digest"
require "json"

module SessionEvidence
  module_function

  def models!(sessions, expected)
    ids = []
    responses = sessions.flat_map do |raw|
      conversations = Delivery.sessions(raw)
      raise "Duplicate conversation" unless (ids & conversations.keys).empty? &&
        !raw.fetch("subagents", {}).key?(raw["conversation_id"])
      ids.concat(conversations.keys)
      conversations.values.flat_map { |child| child.fetch("transcript").select { |e| e["type"] == "PLANNER_RESPONSE" } }
    end
    raise "Wrong response model" unless responses.map { |r| r["model"] }.uniq == [expected]
    responses.size
  end

  # The result for a restored conversation is cumulative. The top-level
  # counters also include children. Count each root once, use conversation
  # counters only to identify partial coverage and known subtotals.
  def summary(sessions)
    totals = %w[steps input_tokens cached_tokens output_tokens].to_h do |name|
      counters = sessions.map { |s| s.dig("usage", name) }
      [name, (counters.sum if counters.all?(Numeric))]
    end
    locals = sessions.flat_map do |raw|
      children = raw.fetch("subagents", {})
      Delivery.sessions(raw).map do |id, part|
        single = raw.slice("version", "model", "streams", "pricing", "billed_cost_usd")
          .merge(part, "conversation_id" => id, "subagents" => {})
        local = AntigravityAgent::Trajectory.new(single, conversation_ids: children.keys)
        value = local.reasoning_tokens
        { "session" => id, "responses" => local.response_indices.uniq.size, "thinking" => value }
      end
    end
    values = locals.filter_map { |c| c["thinking"] }
    missing = locals.size - values.size
    known = values.sum unless values.empty?
    totals.merge("known_thinking_tokens" => known, "missing_thinking_sessions" => missing, "sessions" => locals,
      "thinking_tokens" => (known if missing.zero? && sessions.all? { |s| s.dig("usage", "thinking_tokens").is_a?(Numeric) }))
  end

  def digest(value) = Digest::SHA256.hexdigest(JSON.generate(value))

  def prefix(raw)
    { "id" => raw.fetch("conversation_id"), "stream" => digest(raw.fetch("streams").first),
      "transcripts" => Delivery.sessions(raw).transform_values { |s| [s["transcript"].size, digest(s["transcript"])] } }
  end

  def check_revision!(raw, phases, feedback)
    old = phases.fetch("initial")
    offset = phases.fetch("revision_start")
    raise "Wrong restored session" unless old["id"] == raw.fetch("conversation_id") &&
      digest(raw.fetch("streams").first) == old["stream"] && old.fetch("transcripts").fetch(old["id"]).first == offset
    old["transcripts"].each do |id, (size, sha)|
      raise "Restored transcript changed" unless digest(Delivery.sessions(raw).fetch(id).fetch("transcript").take(size)) == sha
    end
    received = Delivery.received?(raw.fetch("transcript"), offset, feedback)
    raise "Unverified feedback" unless received == phases["delivered"] && (received || phases["revision"] == "agent_timeout")
  end

  def verify_phases!(dir, mode, model)
    phases = Results.read("#{dir}/phases.json")
    raw = Results.read("#{dir}/agent.result.json")
    limits = phases.fetch("budget_s")
    raise "Invalid deadline" unless limits == 5400 && phases.fetch("elapsed_s") >= 0
    order = case mode
    when 3..5 then %w[agent first_check revision_setup revision final_check]
    when 6 then %w[agent review_setup critic revision_setup revision]
    else ["agent"]
    end
    finish = 0
    sequence = phases.fetch("intervals").map do |row|
      start = row.fetch("start_s")
      # Rounded clock readings can overlap by one tenth of a millisecond.
      raise "Invalid interval" unless row.fetch("duration_s") >= 0 && start >= 0 && start + 0.00011 >= finish
      finish = start + row["duration_s"]
      row.fetch("phase")
    end
    raise "Invalid phase sequence" unless sequence.first == "agent" && sequence == (order & sequence) &&
      finish <= phases["elapsed_s"] + 0.00011
    revised = !!phases["revision"]
    if phases["revision_skipped"] || sequence.include?("revision_setup")
      raise "Invalid revision skip" unless !revised && phases["revision_skipped"] == "deadline" &&
        phases["elapsed_s"] >= limits
    end
    raise "Unexpected revision" unless (mode >= 3 || !revised) && raw.fetch("streams").size == (revised ? 2 : 1) &&
      sequence.include?("revision") == revised
    if revised
      raise "Missing revision log" unless File.file?("#{dir}/revision.log")
      check_revision!(raw, phases, File.read("#{dir}/feedback.txt"))
    end
    reports = Results.events("#{dir}/verify/events.jsonl")
    hooks = Results.events("#{dir}/hooks/events.jsonl")
    if (3..5).cover?(mode)
      if phases["reason"] == "no_submission"
        raise "Missing timeout" unless phases["solver"] == "agent_timeout"
      else
        %w[first final].each do |name|
          raise "Changed #{name} patch" unless Digest::SHA256.file("#{dir}/#{name}.patch").hexdigest == phases.fetch("#{name}_sha256")
          id = phases[name]
          if !id
            raise "Unexplained missing #{name} check" unless phases["reason"] == "check_timeout" ||
              phases["elapsed_s"] >= limits || phases["revision"] == "agent_timeout"
            next
          end
          found = reports.select { |e| e["snapshot_id"] == id }
          expected = mode == 3 ? ["sorbet"] : %w[archspec brakeman database_consistency rubocop_rails]
          raise "Invalid #{name} report" unless found.one? && found.first["unchanged_during_check"] &&
            found.first["phase"] == (name == "final" && phases["final_status"] == "same_submission" ? "first" : name) &&
            found.first["checkers"].map { |c| c["checker"] }.sort == expected &&
            found.first["patch_sha256"] == phases["#{name}_sha256"]
        end
        raise "Unexpected feedback" unless revised == (phases["reason"] == "findings")
      end
    elsif mode == 6 && phases["solver"] == "agent_error"
      # The registered historical attempt stopped before the initial
      # handoff. Never synthesize a review, submission or timer notice.
      QuotaContinuation.verify_deadline_source!(dir)
      review = Results.read("#{dir}/critic.json")
      record = Results.read("#{dir}/result.json")
      raise "Unproven deadline adjudication" unless sequence == ["agent"] && phases["elapsed_s"] >= limits &&
        review["status"] == "skipped_initial_error" && !review["verdict"] &&
        raw["exit_code"] == 124 && VerificationModes::TimeoutQuota.interrupted_result(raw) &&
        record.dig("outcome", "name") == "agent_timeout" && record.dig("restarted_from", "mode") == "reverify" &&
        %w[critic_initial.patch critic_session.json critic.log revision.log final.patch].none? { |name| File.exist?("#{dir}/#{name}") }
      phases = phases.merge("solver" => "agent_timeout")
    elsif mode == 6
      verify_critic!(dir, phases, raw, model)
    elsif sequence != ["agent"] || !reports.empty? || !hooks.empty?
      raise "Unexpected intervention"
    end
    reports.each { |row| verify_snapshot!(dir, "verify", row) }
    hooks.select { |row| row["checkers"] }.each { |row| verify_snapshot!(dir, "hooks/snapshots", row) }
    expected = Delivery.trace(raw, reports + hooks.select { |h| h["checkers"] }, revision_start: phases["revision_start"], hooks:)
    ProcessMetrics.delivery_time(expected, phases)
    raise "Delivery evidence mismatch" unless Results.read("#{dir}/delivery.json") == expected
    phases
  end

  def verify_snapshot!(dir, folder, row)
    id = row.fetch("snapshot_id")
    raise "Invalid snapshot" unless id.match?(/\A[\w-]+\z/) &&
      Digest::SHA256.file("#{dir}/#{folder}/#{id}.patch").hexdigest == row["patch_sha256"]
  end

  def verify_critic!(dir, phases, raw, model)
    raise "Changed final patch" unless Digest::SHA256.file("#{dir}/final.patch").hexdigest == phases.fetch("final_sha256")
    review = Results.read("#{dir}/critic.json")
    status = review.fetch("status")
    path = "#{dir}/critic_initial.patch"
    raise "Changed initial patch" unless Digest::SHA256.file(path).hexdigest == review.fetch("patch_sha256")
    raise "Wrong critic revision" unless !!phases["revision"] == (status == "revision_triggered")
    if status == "skipped_empty_diff"
      raise "Nonempty submission" unless File.zero?(path)
      return
    end
    timed = %w[no_review_time preparation_timeout review_timeout no_revision_time].include?(status)
    if timed
      raise "Unproven review deadline" unless phases["elapsed_s"] >= phases["budget_s"] || phases["solver"] == "agent_timeout"
      return if %w[no_review_time preparation_timeout].include?(status)
    end
    reviewer = Results.read("#{dir}/critic_session.json")
    raise "Wrong review workspace" unless review["tree_verified"] && review["unchanged"] &&
      review["independent"] && review["tree_sha256"]&.match?(/\A[a-f0-9]{64}\z/) &&
      review["base_sha256"]&.match?(/\A[a-f0-9]{64}\z/) &&
      reviewer["version"] == raw["version"] && (Delivery.sessions(raw).keys & Delivery.sessions(reviewer).keys).empty?
    models!([raw, reviewer], model)
    if status == "review_timeout"
      raise "Wrong timeout" unless reviewer["outcome"] == "agent_timeout"
      return
    end
    prompts = reviewer.fetch("transcript").select { |row| row["type"] == "USER_INPUT" }
    raise "Changed review prompt" unless prompts.one? &&
      Digest::SHA256.hexdigest(Delivery.request(prompts.first.fetch("content"))) == review["prompt_sha256"]
    critic = VerificationModes::Reviewer
    text = critic.final_response(reviewer)
    verdict = critic.verdict(text)
    statuses = verdict == "approved" ? ["completed_approved"] : %w[revision_triggered no_revision_time]
    raise "Invalid reviewer verdict" unless review["complete_prompt"] && text == review["critique"] &&
      verdict && verdict == review.fetch("verdict") && statuses.include?(status)
    if status == "revision_triggered"
      raise "Changed reviewer handoff" unless File.read("#{dir}/feedback.txt") == critic.handoff(text)
    end
  end
end
