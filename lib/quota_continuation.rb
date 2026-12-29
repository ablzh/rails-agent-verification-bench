# frozen_string_literal: true

require "digest"
require "json"
require "open3"
require_relative "run_control"

# The High 02 schedule stays byte-for-byte frozen. Only this schedule
# crosses revisions. Replications must match their own inputs exactly.
module QuotaContinuation
  ORIGINAL = "2378f5f62666e73c23e5a5e0ea7e8da7abedefc22fe19659fd6e8512dbd0f916"
  RECORD = "docs/protocol-v1.0-high-02-addendum-01.json"
  BOUNDARY = 16
  CELL = "r1__ft-active-storage-tracking__mode2-skills"
  WEEKLY_BOUNDARY = 51
  WEEKLY_CELL = "r1__ft-local-time-human-clock__mode4-batch"
  DEADLINE_BOUNDARY = 103
  DEADLINE_CELL = "r1__ft-entropy-sweep__mode6-critic"
  # Positions with a second attempt before the deadline amendment.
  RETRIED = [16, 51, 86].freeze
  module_function

  def registered?(plan) = plan.dig("inputs", "series") == ORIGINAL

  # The two historical receipts predate usable post-error readings. Never
  # reinterpret another ambiguous failure using a later balance.
  def historical_interruption?(plan, cell, path)
    return false unless registered?(plan) && File.basename(path) == "attempt-001"
    record = case cell.fetch("cell_id")
    when CELL then registration
    when WEEKLY_CELL then registration["weekly_interruption"]
    end
    record && Digest::SHA256.file(File.join(path, "saved.json")).hexdigest == record.fetch("interrupted_receipt_sha256")
  end

  def historical_deadline?(plan, cell, path)
    registered?(plan) && cell["cell_id"] == DEADLINE_CELL && File.basename(path) == "attempt-001" &&
      registration["solver_deadline"] && deadline_receipt?(path)
  end

  def deadline_receipt?(path)
    file = File.join(path, "saved.json")
    !File.symlink?(file) && Digest::SHA256.file(file).hexdigest ==
      registration.fetch("solver_deadline").fetch("interrupted_receipt_sha256")
  end

  # The historical CLI error predates our timer notice. Only the exact
  # registered receipt authorizes grading its saved patch. Recheck copied
  # inputs too, including on a retry after a technical verifier failure.
  def verify_deadline_source!(dir)
    attempt = File.expand_path("../..", dir)
    source = File.join(File.dirname(attempt), "attempt-001")
    raise "Unregistered deadline" unless deadline_receipt?(source)
    receipt = Results.read("#{source}/saved.json")
    original = File.join(source, registration.fetch("model"), receipt.fetch("trial"))
    meta = Results.read("#{attempt}/attempt.json")
    valid = if attempt == source
      File.expand_path(dir) == original && meta["series"] == registration.dig("solver_deadline", "prior_series")
    else
      meta["action"] == "reverify" && meta["series"] == registration.fetch("continuation_series")
    end
    raise "Wrong deadline source" unless valid && meta["cell_id"] == DEADLINE_CELL &&
      Series.receipt(original, receipt.fetch("trial")) == receipt
    expected = receipt.fetch("artifacts").merge("agent.patch" => receipt.fetch("patch_sha256"))
    raise "Changed deadline evidence" unless Series.files(dir, expected.keys) == expected
    raise "Changed trajectory" unless Series.files(original, ["trajectory.json"]) == Series.files(dir, ["trajectory.json"])
  end

  # The pinned execution digest covers this module. Read it from the
  # committed addendum once, outside the measured work of any trial.
  def registration
    @registration ||= begin
      root = File.expand_path("..", __dir__)
      bytes, status = Open3.capture2("git", "-C", root, "show", "HEAD:#{RECORD}")
      raise unless status.success? && File.binread(File.join(root, RECORD)) == bytes.b
      data = JSON.parse(bytes)
      weekly = data.fetch("weekly_interruption")
      deadline = data.fetch("solver_deadline")
      raise unless data.fetch("original_series") == ORIGINAL && data.fetch("retry_cell") == CELL &&
        data.fetch("graded_at_amendment") == BOUNDARY - 1 && weekly.fetch("retry_cell") == WEEKLY_CELL &&
        weekly.fetch("graded_at_amendment") == WEEKLY_BOUNDARY - 1 &&
        deadline.fetch("cell") == DEADLINE_CELL && deadline.fetch("graded_at_amendment") == DEADLINE_BOUNDARY - 1 &&
        deadline.fetch("adjudication") == "agent_timeout" && deadline.fetch("action") == "reverify" &&
        [ORIGINAL, weekly.fetch("prior_series"), deadline.fetch("prior_series"), data.fetch("continuation_series")].uniq.size == 4
      data.freeze
    end
  end

  def matching_inputs?(plan, current)
    original = plan.fetch("inputs")
    return current == original unless registered?(plan)

    current.fetch("series") == registration.fetch("continuation_series") &&
      current.except("code", "series") == original.except("code", "series")
  end

  def execution_series(plan, cell, attempt)
    return plan.dig("inputs", "series") unless registered?(plan)
    position = plan.fetch("cells").index(cell) + 1
    return ORIGINAL if attempt == "attempt-001" && position <= BOUNDARY

    weekly = registration["weekly_interruption"]
    if weekly && ((attempt == "attempt-001" && position <= WEEKLY_BOUNDARY) ||
                  (attempt == "attempt-002" && position == BOUNDARY))
      return weekly.fetch("prior_series")
    end
    if (deadline = registration["solver_deadline"])
      return deadline.fetch("prior_series") if (attempt == "attempt-001" && position <= DEADLINE_BOUNDARY) ||
        (attempt == "attempt-002" && RETRIED.include?(position))
    end
    registration.fetch("continuation_series")
  end

  # History verifies every saved.json against the actual trial files.
  # Bind those receipts, reservations and the two logs outside the receipts
  # without including later audit files, exports or additional attempts.
  def evidence_sha256(plan, runs, through: BOUNDARY)
    root = File.realpath(runs)
    inventory = {}
    plan.fetch("cells").take(through).each_with_index do |cell, i|
      attempts = RETRIED.include?(i + 1) && i + 1 < through ? 2 : 1
      1.upto(attempts) do |number|
        base = "r#{cell.fetch('rep')}/#{cell.fetch('task')}/#{cell.fetch('mode')}/attempt-00#{number}"
        paths = %w[attempt.json saved.json] + Dir.glob("*/*/{trajectory.json,verifier.log}", base: "#{root}/#{base}")
        paths.sort.each do |name|
          path = "#{root}/#{base}/#{name}"
          raise unless File.realpath(path) == path
          inventory["#{base}/#{name}"] = Digest::SHA256.file(path).hexdigest
        end
      end
    end
    Digest::SHA256.hexdigest(JSON.generate(inventory))
  end

  def verify!(plan, path, runs)
    return unless registered?(plan)
    bytes = File.binread(path)
    raise unless !File.symlink?(path) && Digest::SHA256.hexdigest(bytes) == registration.fetch("schedule_sha256") &&
      JSON.parse(bytes) == plan && plan.fetch("cells").fetch(BOUNDARY - 1).fetch("cell_id") == CELL &&
      evidence_sha256(plan, runs) == registration.fetch("evidence_sha256")
    if (weekly = registration["weekly_interruption"])
      raise unless plan.fetch("cells").fetch(WEEKLY_BOUNDARY - 1).fetch("cell_id") == WEEKLY_CELL &&
        evidence_sha256(plan, runs, through: WEEKLY_BOUNDARY) == weekly.fetch("evidence_sha256")
    end
    if (deadline = registration["solver_deadline"])
      raise unless plan.fetch("cells").fetch(DEADLINE_BOUNDARY - 1).fetch("cell_id") == DEADLINE_CELL &&
        evidence_sha256(plan, runs, through: DEADLINE_BOUNDARY) == deadline.fetch("evidence_sha256")
    end
  rescue StandardError
    raise RunControl::Failure, "Cannot verify the High 02 addendum, schedule or archived attempts. Preserve the archive."
  end
end
