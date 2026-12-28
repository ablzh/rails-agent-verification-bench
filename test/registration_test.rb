# frozen_string_literal: true

require_relative "../repro/registration"

registration = JSON.parse(File.read("#{Repro::ROOT}/docs/protocol-v1.0.json"))
runtime = Series::VERSIONS.fetch("runtime")
amendment = QuotaContinuation.registration
changes = amendment.fetch("measurement_changes_sha256")
raise "Unexpected measurement changes" unless changes.keys.sort ==
  %w[bin/run_matrix lib/critic.rb lib/dashboard.rb lib/provider.rb lib/quota_continuation.rb lib/results.rb
     lib/series.rb lib/submission.rb lib/timeout_quota.rb]
prior = JSON.parse(Repro.git(Repro::ROOT, "show", "#{amendment.fetch('previous_addendum_commit')}:#{QuotaContinuation::RECORD}"))
fixed = %w[original_series schedule_sha256 evidence_sha256 retry_cell interrupted_at_utc graded_at_amendment
           interrupted_receipt_sha256 historical_post_error_reading]
raise "Changed historical recovery" unless prior.values_at(*fixed) == amendment.values_at(*fixed) &&
  prior["main_attempts_between_editions"] == 0 && amendment["historical_post_error_reading"] == false &&
  amendment.fetch("interrupted_receipt_sha256").match?(/\A[a-f0-9]{64}\z/)
weekly = amendment.fetch("weekly_interruption")
raise "Wrong weekly recovery" unless weekly.fetch("prior_series") == prior.fetch("continuation_series") &&
  weekly.fetch("prior_normalized_bench_sha256") == prior.fetch("normalized_bench_sha256") &&
  weekly.fetch("prior_runner_commit") == prior.fetch("runner_commit") && amendment["main_attempts_between_editions"] == 36 &&
  weekly.values_at("graded_at_amendment", "attempts_at_amendment", "ungraded_attempts_at_amendment",
    "retry_from_attempt", "scope", "original_decision", "adjudication") == [50, 52, 2, 1, "exact_receipt_only", "ambiguous", "quota"] &&
  weekly["historical_post_error_reading"] == false && weekly.dig("later_diagnostic", "historical_measurement") == false &&
  Time.iso8601(weekly.dig("later_diagnostic", "started_at_utc")) > Time.iso8601(weekly.fetch("interrupted_at_utc")) &&
  %w[evidence_sha256 interrupted_receipt_sha256].all? { |key| weekly.fetch(key).match?(/\A[a-f0-9]{64}\z/) }
rule = amendment.fetch("subsequent_quota_retry")
raise "Wrong quota rule" unless rule.fetch("required_diagnostic") == VerificationModes::TimeoutQuota::HTTP &&
  rule["same_invocation_and_record"] && rule["message_can_authorize_retry"] == false && rule["minimum_empty_windows"] == 1 &&
  rule["fresh_windows_required"] == %w[5h weekly] && rule["ambiguous"] == "stop_ungraded" &&
  rule["probe_after"] == %w[solver_error critic_error revision_error solver_timeout critic_timeout revision_timeout]
raise "Wrong disabled-window rule" unless rule.fetch("disabled_5h") == { "requires_weekly_remaining_pct" => 0,
  "requires_future_weekly_reset" => true, "requires_absent_5h_reset" => true, "permits_start" => false } &&
  rule["before_solver"] == "two_fresh_positive_numeric_balances_with_future_resets" &&
  rule["probe_failure"] == "record_sanitized_reason_stop_ungraded"
raise "Source drift" unless registration.fetch("measurement_sha256").merge(changes) == Series.files(Repro::ROOT,
  %w[bin/* lib/**/*.rb docker/* modes/**/* Gemfile Gemfile.lock versions.yml])
raise "Wrong amendment" unless amendment.fetch("original_series") == registration.fetch("series") &&
  amendment.fetch("schedule_sha256") == registration.dig("private_artifact_sha256", "work/high-02/schedule.json") &&
  amendment.values_at("model", "agy_cli", "scheduled_cells", "shared_budget_minutes") ==
    registration.values_at("model", "agy_cli", "scheduled_cells", "shared_budget_minutes") &&
  amendment.values_at("graded_at_amendment", "ungraded_attempts_at_amendment", "retry_from_attempt",
    "retry_action", "max_retries_per_cell") == [15, 1, 1, "quota", 3]
raise "Wrong execution contract" unless registration["runtime"] == runtime &&
  registration["agy_cli"] == "1.6.4" && registration["model"] == "gemini-helium-high" &&
  registration["shared_budget_minutes"] == 90 && registration["phase_reservations"] == false &&
  !registration.key?("mode6_handoff_minutes") && registration["series_root"] == "work/high-02" &&
  registration.values_at("scheduled_cells", "seed", "controls", "nested_human_controls") == [360, 295, 60, 24]
cycle = registration.fetch("submission")
raise "Wrong feedback contract" unless cycle["max_automatic_returns"] == [0, 0, 1, 1, 1, 1] &&
  cycle.fetch("voluntary_check_limit").nil? && cycle["require_original_session"] && cycle["complete_report_required"]
hooks = registration.fetch("hooks")
raise "Wrong routing contract" unless hooks["recipient"] == "author" && hooks["live_child_forwarding"] == false &&
  hooks["revalidate_at"] == %w[completion dispatch] && hooks["scope"] == "per_checker" &&
  hooks["pilot_evidence"] == %w[plan start completion decision recipient_receipt] &&
  hooks["checker_budget_seconds"] == 48 && hooks["require_each_numbered_item"]
critic = registration.fetch("critic")
raise "Wrong review contract" unless critic["reviews"] == 1 && critic["independent_read_only_project"] &&
  critic["mandatory_format"] == false && critic["approval"] == "standalone_APPROVED" &&
  critic["handoff"] == "verbatim_final_response" && critic["model"] == runtime.fetch("model")
analysis = registration.fetch("analysis")
raise "Wrong analysis contract" unless !analysis.key?("finding_clearance") && analysis["primary_family_size"] == 5 &&
  analysis.dig("secondary", "contrast") == "hooks_minus_batch" && analysis.dig("secondary", "holm") == false &&
  analysis.dig("reaction", "unit") == "solution" && analysis.dig("reaction", "requires") ==
    %w[complete_automatic_receipt later_solver_turn verified_endpoint_patches] &&
  analysis.dig("reaction", "states") == %w[changed no_final_difference unknown not_applicable]
raise "Changed prior exposure" unless registration.dig("previous_registration", "included_in_main") == false &&
  registration.dig("previous_registration", "graded") == 7 && registration.dig("previous_registration", "interrupted") == 1
puts "Runtime, submission, routing, independent review and analysis contract verified"
plan = Repro.design
raise "Changed retry cell" unless plan.fetch("cells")[15].fetch("cell_id") == amendment.fetch("retry_cell")
raise "Changed weekly retry cell" unless plan.fetch("cells")[50].fetch("cell_id") == weekly.fetch("retry_cell")
raise "Unexpected design" unless plan.fetch("cells").size == 360 && !plan.key?("inputs")
raise "Unstable schedule" unless plan == Repro.design
raise "Changed order" unless Digest::SHA256.hexdigest(JSON.generate(plan.fetch("cells"))) == registration.fetch("cell_order_sha256")
controls = Repro.controls(plan)
raise "Control set changed" unless Digest::SHA256.hexdigest(JSON.generate(controls)) ==
  registration.fetch("private_artifact_sha256").fetch("work/controls.json")
raise "Assignment changed" unless controls.size == 60 &&
  controls.values.count { |roles| roles.include?("human") } == 24
plan["cells"].last.replace(plan["cells"].first)
begin
  Repro.controls(plan)
  raise "Duplicate cell accepted"
rescue RuntimeError => e
  raise unless e.message.include?("duplicate schedule")
end
puts "Isolated design regenerated twice, 360 unique cells and original 60/24 controls confirmed"
