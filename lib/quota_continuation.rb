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
  module_function

  def registered?(plan) = plan.dig("inputs", "series") == ORIGINAL

  # Adjudicated before post-error metering existed. This exact receipt
  # remains eligible without inventing a historical usage measurement.
  def historical_interruption?(plan, cell, path)
    registered?(plan) && cell.fetch("cell_id") == CELL && File.basename(path) == "attempt-001" &&
      Digest::SHA256.file(File.join(path, "saved.json")).hexdigest == registration.fetch("interrupted_receipt_sha256")
  end

  # The pinned execution digest covers this module. Read it from the
  # committed addendum once, outside the measured work of any trial.
  def registration
    @registration ||= begin
      root = File.expand_path("..", __dir__)
      bytes, status = Open3.capture2("git", "-C", root, "show", "HEAD:#{RECORD}")
      raise unless status.success? && File.binread(File.join(root, RECORD)) == bytes.b
      data = JSON.parse(bytes)
      raise unless data.fetch("original_series") == ORIGINAL && data.fetch("retry_cell") == CELL &&
        data.fetch("graded_at_amendment") == BOUNDARY - 1 && data.fetch("continuation_series") != ORIGINAL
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
    return ORIGINAL if attempt == "attempt-001" && plan.fetch("cells").take(BOUNDARY).include?(cell)

    registration.fetch("continuation_series")
  end

  # History verifies every saved.json against the actual trial files.
  # Bind those receipts, reservations and the two logs outside the receipts
  # without including later audit files, exports or additional attempts.
  def evidence_sha256(plan, runs)
    root = File.realpath(runs)
    inventory = {}
    plan.fetch("cells").take(BOUNDARY).each do |cell|
      base = "r#{cell.fetch('rep')}/#{cell.fetch('task')}/#{cell.fetch('mode')}/attempt-001"
      paths = %w[attempt.json saved.json] + Dir.glob("*/*/{trajectory.json,verifier.log}", base: "#{root}/#{base}")
      paths.sort.each do |name|
        path = "#{root}/#{base}/#{name}"
        raise unless File.realpath(path) == path
        inventory["#{base}/#{name}"] = Digest::SHA256.file(path).hexdigest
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
  rescue StandardError
    raise RunControl::Failure, "Cannot verify the High 02 addendum, schedule or original 16 attempts. Preserve the archive."
  end
end
