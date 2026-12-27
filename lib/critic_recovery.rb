# frozen_string_literal: true

require "digest"
require "json"
require_relative "run_control"

# Protocol v1.0 addendum 02. One immutable schedule crosses one code
# revision. A fresh replication has its own schedule and no exception.
module CriticRecovery
  REGISTRATION = JSON.parse(File.read(File.expand_path("../docs/protocol-v1.0-addendum-02.json", __dir__))).freeze
  CELL = "r1__ft-i18n-support__mode6-critic"
  FAILURE = "Critic unavailable: Incomplete reviewer prompt"
  module_function

  def registered?(plan)
    plan.dig("inputs", "series") == REGISTRATION.fetch("original_series")
  end

  def matching_inputs?(plan, current)
    original = plan.fetch("inputs")
    return current == original unless registered?(plan)

    current.fetch("series") == REGISTRATION.fetch("continuation_series") &&
      current.except("code", "series") == original.except("code", "series")
  end

  def execution_series(plan, cell, attempt)
    original = plan.dig("inputs", "series")
    return original unless registered?(plan)
    return original if attempt == "attempt-001" && plan.fetch("cells").first(8).include?(cell)

    REGISTRATION.fetch("continuation_series")
  end

  # The private inventory predates the amendment. It includes all eight
  # attempts, the schedule, protocol lock and control selection. Later audit
  # files and CSV exports do not replace any of these bytes.
  def verify!(plan, runs, schedule = nil)
    return unless registered?(plan)
    work = File.realpath(File.dirname(runs))
    source = File.join(work, "schedule.json")
    raise unless File.realpath(runs) == File.join(work, "matrix-runs")
    raise if schedule && File.realpath(schedule) != source
    bytes = File.binread(source)
    cell = plan.fetch("cells").fetch(7)
    raise unless Digest::SHA256.hexdigest(bytes) == REGISTRATION.fetch("schedule_sha256") &&
      JSON.parse(bytes) == plan && cell.fetch("cell_id") == CELL

    manifest = File.binread(File.join(work, "incident-008/evidence.sha256"))
    raise unless Digest::SHA256.hexdigest(manifest) == REGISTRATION.fetch("evidence_sha256")
    manifest.each_line do |line|
      sha, relative = line.chomp.split("  ", 2)
      raise unless relative.start_with?("work/") && !relative.split("/").include?("..")
      path = File.join(work, relative.delete_prefix("work/"))
      raise unless File.realpath(path) == path && Digest::SHA256.file(path).hexdigest == sha
    end
    # No other evidence can turn the archived handoff into a scored or
    # revised trial. In particular, never rerun an already graded patch.
    attempt = File.join(runs, "r#{cell.fetch("rep")}", cell.fetch("task"), cell.fetch("mode"), "attempt-001")
    raise if Dir.glob("#{attempt}/**/{revision.log,evidence.json,checks.json,verifier.log,timeout_quota.json}").any?
  rescue StandardError
    raise RunControl::Failure, "Cannot verify the registered schedule and original eight attempts. Preserve the incident archive."
  end

  def retry?(plan, cell, result, count)
    count == 1 && registered?(plan) && cell.fetch("cell_id") == CELL &&
      result.fetch("outcome").values_at("name", "scored", "detail") == ["agent_error", false, FAILURE]
  end
end
