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

  # The pinned execution digest covers this module. Read it from the
  # committed addendum once, outside the measured work of any trial.
  def registration
    @registration ||= begin
      root = File.expand_path("..", __dir__)
      bytes, status = Open3.capture2("git", "-C", root, "show", "HEAD:#{RECORD}")
      raise unless status.success? && File.binread(File.join(root, RECORD)) == bytes.b
      data = JSON.parse(bytes)
      weekly = data.fetch("weekly_interruption")
      raise unless data.fetch("original_series") == ORIGINAL && data.fetch("retry_cell") == CELL &&
        data.fetch("graded_at_amendment") == BOUNDARY - 1 && weekly.fetch("retry_cell") == WEEKLY_CELL &&
        weekly.fetch("graded_at_amendment") == WEEKLY_BOUNDARY - 1 &&
        [ORIGINAL, weekly.fetch("prior_series"), data.fetch("continuation_series")].uniq.size == 3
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
    registration.fetch("continuation_series")
  end

  # History verifies every saved.json against the actual trial files.
  # Bind those receipts, reservations and the two logs outside the receipts
  # without including later audit files, exports or additional attempts.
  def evidence_sha256(plan, runs, through: BOUNDARY)
    root = File.realpath(runs)
    inventory = {}
    plan.fetch("cells").take(through).each do |cell|
      attempts = through == WEEKLY_BOUNDARY && cell.fetch("cell_id") == CELL ? 2 : 1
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
  rescue StandardError
    raise RunControl::Failure, "Cannot verify the High 02 addendum, schedule or archived attempts. Preserve the archive."
  end
end
