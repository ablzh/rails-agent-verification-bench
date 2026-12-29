# frozen_string_literal: true

require "tmpdir"
require_relative "bench"
require_relative "../analysis/blind_review/batch"

module Repro
  module_function

  # Exercise the runner's real shuffle and binding without touching the live
  # schedule, trial directories, quota, OAuth credentials or review adapters.
  def design
    Dir.mktmpdir("verification-design") do |dir|
      file = "#{dir}/schedule.json"
      out, status = Open3.capture2e(RbConfig.ruby, "#{ROOT}/bin/run_matrix", "--dry-run", "--no-quota-check",
        "--schedule", file, "--runs-dir", "#{dir}/runs", "--csv", "#{dir}/runs.csv")
      raise "Schedule generation failed: #{out}" unless status.success?
      plan = JSON.parse(File.read(file))
      raise "Wrong design" unless plan.values_at("seed", "model", "reps", "total") ==
        [295, "gemini-helium-high", 3, 360] && !plan.key?("pilot") && out.include?("done=0 | pending=360")
      plan
    end
  end

  def controls(plan)
    roles = BlindReview.assignment(plan, "main")
    selected = roles.select { |_, r| r.include?("repeat") }
    nested = roles.select { |_, r| r.include?("human") }
    raise "Wrong control assignment" unless selected.size == 60 && nested.size == 24 && (nested.keys - selected.keys).empty?
    selected
  end

  def registration(bench)
    plan = design
    selected = controls(plan)
    original = Results.read("#{ROOT}/docs/protocol-v1.0.json")
    amendment = QuotaContinuation.registration
    Dir.mktmpdir("verification-binding") do |dir|
      schedule = "#{dir}/schedule.json"
      Series.bind!(plan, schedule, Lemans::Config.load_file(bench), "#{dir}/runs")
      current = plan.fetch("inputs")
      # Reconstruct the original schedule only in memory. Check the current
      # execution separately using the same comparison as the live runner.
      old = current.except("series").merge("code" => original.fetch("measurement_sha256"))
      old["series"] = Digest::SHA256.hexdigest(JSON.generate([plan.except("inputs"), old]))
      plan["inputs"] = old
      raise "Unregistered continuation" unless QuotaContinuation.registered?(plan) &&
        QuotaContinuation.matching_inputs?(plan, current) &&
        current.fetch("code") == old.fetch("code").merge(amendment.fetch("measurement_changes_sha256"))
      # Rebuild each intervening runner from the published edition with
      # the same non-code inputs and original ordering of measured paths.
      edition = amendment
      %w[solver_deadline weekly_interruption].each do |boundary|
        prior = JSON.parse(git(ROOT, "show", "#{edition.fetch('previous_addendum_commit')}:#{QuotaContinuation::RECORD}"))
        code = old.fetch("code").merge(prior.fetch("measurement_changes_sha256")).sort.to_h
        middle = old.except("series").merge("code" => code)
        digest = Digest::SHA256.hexdigest(JSON.generate([plan.except("inputs"), middle]))
        raise "Wrong intermediate runner" unless digest == prior.fetch("continuation_series") &&
          digest == edition.fetch(boundary).fetch("prior_series")
        edition = prior
      end
      schedule_sha = Digest::SHA256.hexdigest(JSON.pretty_generate(plan))
      raise "Changed original schedule" unless schedule_sha == amendment.fetch("schedule_sha256")
      plan.fetch("inputs").slice("series", "profile").merge(
        "model" => plan.fetch("model"), "seed" => plan.fetch("seed"), "scheduled_cells" => plan.fetch("total"),
        "agy_cli" => plan.dig("inputs", "agy"), "controls" => selected.size,
        "nested_human_controls" => selected.values.count { |r| r.include?("human") },
        "cell_order_sha256" => Digest::SHA256.hexdigest(JSON.generate(plan.fetch("cells"))),
        "rubric_sha256" => Digest::SHA256.hexdigest(BlindReview::RUBRIC),
        "private_artifact_sha256" => {
          "work/high-02/schedule.json" => schedule_sha,
          "work/controls.json" => Digest::SHA256.hexdigest(JSON.generate(selected))
        })
    end
  end
end

if $PROGRAM_NAME == __FILE__
  abort "Usage: bundle exec ruby repro/registration.rb [registered bench directory]" if ARGV.size > 1
  Repro.check!
  root = ARGV.fetch(0, "#{Repro::ROOT}/work/high-02/bench-ready")
  manifest = JSON.parse(File.read("#{Repro::ROOT}/docs/protocol-v1.0.json"))
  actual = Repro.registration(root)
  different = actual.keys.reject { |k| actual[k] == manifest[k] }
  abort "Different registered inputs: #{different.join(', ')}" unless different.empty?
  puts "Registered series #{actual.fetch('series')} matches. Temporary design only (360 cells, 60 controls, 24 nested)."
  puts "Continuation #{QuotaContinuation.registration.fetch('continuation_series')} matches."
end
