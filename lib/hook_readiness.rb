# frozen_string_literal: true

require_relative "../modes/hooks/paths"
require_relative "delivery"

# Check both sides of the first handoff, but only early executions and
# receipts can demonstrate that the pre-submission intervention ran.
class HookReadiness
  DATABASE = "database_consistency"
  EVENTS = %w[hook_planned hook_started hook_clean diagnostic_generated diagnostic_sent diagnostic_skipped].freeze

  def self.evaluate(events, items, root:, first_at:)
    new(events, items, root, first_at).evaluate
  rescue KeyError, ArgumentError, TypeError, NoMethodError => e
    { execution: "FAIL", delivery: "FAIL", errors: ["invalid hook evidence (#{e.class})"] }
  end

  def initialize(events, items, root, first_at)
    @events, @items, @root = events, items, root
    @first = Time.iso8601(first_at)
    @errors = []
    @misses = []
    @runs = @received = 0
    @deferred = false
    @seen = {}
  end

  def evaluate
    @errors << "missing hook handoff" unless @events.any? { |e| e["event"] == "hook_handoff" }
    @events.slice_after { |e| e["event"] == "hook_handoff" }.each_with_index do |phase, index|
      @early = index.zero?
      @phase = phase
      inspect_phase
    end
    { execution: status(@errors, @runs), delivery: status(@misses, @received),
      early_runs: @runs, early_receipts: @received, errors: @errors + @misses }
  end

  private

  def status(errors, count)
    return "FAIL" if errors.any?
    count.positive? ? "PASS" : "NOT EXERCISED"
  end

  def inspect_phase
    batches = Hash.new { |h, k| h[k] = [] }
    @phase.each_with_index do |event, index|
      kind = event.fetch("event")
      if kind.end_with?("_error", "_timeout") || (kind == "hook_missed" && event.fetch("selected").any?)
        @errors << kind
      end
      next unless EVENTS.include?(kind) || event["checkers"]
      batches[event.fetch("diag_id")] << [event, index]
    end
    batches.each { |id, rows| inspect_batch(id, rows) }
  end

  def inspect_batch(id, rows)
    plan = rows.first.first
    events = rows.map(&:first)
    unless !@seen[id] && plan["event"] == "hook_planned" && events.count { |e| e["event"] == "hook_planned" } == 1 &&
        plan["snapshot_id"] == id && plan["version"]&.match?(/\A[0-9a-f]{64}\z/)
      @errors << "unmatched hook plan #{id}"
      return
    end
    @seen[id] = true
    selected = plan.fetch("selected")
    expected = HookPaths.select_tools(plan.fetch("paths"))
    ready = plan.fetch("database").fetch("ready")
    expected |= [DATABASE] if ready && @deferred
    postponed = !ready && expected.delete(DATABASE) ? [DATABASE] : []
    @deferred = !ready && (@deferred || postponed.any?)
    if selected.sort != expected.sort || plan.fetch("deferred") != postponed ||
        plan.fetch("input_versions").keys.sort != selected.sort
      @errors << "incorrect tool selection #{id}"
    end
    return if selected.empty? && rows.one?

    reports = rows.select { |e, _| e["checkers"] }
    report, finish = reports.first
    starts = rows.select { |e, _| e["event"] == "hook_started" }
    if !reports.one? || selected.empty? || report["snapshot_id"] != id ||
        !%w[diagnostic_generated hook_clean].include?(report["event"]) ||
        %w[author root version selected input_versions paths database].any? { |field| report[field] != plan[field] } ||
        report["checkers"].map { |r| r["checker"] }.sort != selected.sort ||
        starts.map { |e, _| e["checker"] }.sort != selected.sort ||
        (plan["author"] && plan["root"] != @root) ||
        (!plan["author"] && !plan["concurrent_edits"] && !plan["reconciled"])
      @errors << "incomplete hook batch #{id}"
      return
    end
    warnings = []
    report["checkers"].each do |check|
      name = check.fetch("checker")
      start, position = starts.find { |e, _| e["checker"] == name }
      input = plan.fetch("input_versions").fetch(name)
      valid = check["inputs_unchanged"]
      times = [plan, start, report].map { |r| Time.iso8601(r.fetch("timestamp")) }
      if position >= finish || times != times.sort || (@early && times.last > @first) ||
          start["version"] != plan["version"] || start["input_version"] != input ||
          !input.match?(/\A[0-9a-f]{64}\z/) || check["error"] || check["skipped"] ||
          check["ok"] != check.fetch("findings").empty? || valid != (check.fetch("observed") == input) ||
          (valid && !report["unchanged_during_check"] && !(name == "rubocop_rails" && check["scope"].is_a?(Array)))
        @errors << "unverified #{id} #{name}"
      elsif valid && @early
        @runs += 1
      end
      warnings << name if check["findings"].any?
    end
    @errors << "inconsistent findings #{id}" unless (report["event"] == "hook_clean") == warnings.empty?
    decisions = rows.select { |e, _| %w[diagnostic_sent diagnostic_skipped].include?(e["event"]) }
    unless decisions.flat_map { |e, _| e.fetch("tools") }.sort == warnings.sort
      @misses << "missing, unexpected or repeated dispatch #{id}"
      return
    end
    decisions.each do |event, index|
      event.fetch("tools").each do |tool|
        unless index > finish && valid_decision?(report, finish, tool, event, index)
          @misses << "unverified delivery or skip #{id} #{tool}"
        end
      end
    end
  end

  def valid_decision?(report, finish, tool, event, index)
    id, author, root = report.values_at("diag_id", "author", "root")
    version = report.fetch("input_versions").fetch(tool)
    return false unless event.values_at("author", "root", "version") == report.values_at("author", "root", "version") &&
      event.dig("input_versions", tool) == version
    check = report["checkers"].find { |c| c["checker"] == tool }
    observed = event.dig("observed", tool)
    turn = @phase.each_index.find do |i|
      row = @phase[i]
      i > finish && row["event"] == "hook_invocation" && row["author"] == author && row["root"] == root
    end
    if event["event"] == "diagnostic_skipped"
      case event["reason"]
      when "stale"
        return observed&.match?(/\A[0-9a-f]{64}\z/) && observed != version &&
          (check["inputs_unchanged"] || observed == check["observed"])
      when "no_next_invocation"
        return check["inputs_unchanged"] && !turn && @phase.last["event"] == "hook_handoff"
      when "concurrent_edits" then return !author && report["concurrent_edits"]
      when "unknown_author" then return !author && report["reconciled"]
      else return false
      end
    end
    # No verified terminal-child signal is available in this CLI.
    return false unless author && root == @root && event["route"] == "author" && event["recipient"] == author &&
      turn && turn < index && @phase[turn]["invocation"] == event["invocation"] &&
      check["inputs_unchanged"] && observed == version
    items = @items.select { |r| r["phase"] == "hook" && r["id"] == id && r["checker"] == tool }
    expected = Feedback.rows(report).select { |r| r["checker"] == tool }
    return false unless items.map { |r| r["number"] } == expected.map { |r| r["number"] }
    return false unless items.all? do |item|
      receipt = item.fetch("receipts").first
      item["intended"] == [author] && item["receipts"].one? && receipt["session"] == author &&
        %w[SYSTEM_MESSAGE GENERIC].include?(receipt["channel"]) && (!@early || receipt["before_first"] != false)
    end
    @received += items.size if @early
    true
  end
end
