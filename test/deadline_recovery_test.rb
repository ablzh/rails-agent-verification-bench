# frozen_string_literal: true

# Synthetic one-step trial, the real Lemans restart and file store.
# Only the verifier is stubbed. Any attempt to build an agent fails.
require "tmpdir"
require_relative "../lib/series"

def Provider.quota(*) = raise("Unexpected quota call")
Lemans::Agents.define_singleton_method(:build) { |*| raise "Unexpected solver" }
class Lemans::Trial
  def verify!(_task, patches)
    raise "Wrong patch" unless patches == [""]
    raise Lemans::VerifierError, "synthetic grading failure" if Thread.current[:fail_grade]
    store.save_artifact(result, JSON.generate(visible_exit: 1), path: "evidence.json")
    Verifier::Verification.new(reward: 0.0, features: nil)
  end
end

Ticket = Struct.new(:name, :config) do
  def digest = "task"
  def tags = []
  def metadata = {}
  def multistep? = false
  def steps = 1
  def verifiable? = true
  def final_step? = true
end

def rejected
  yield
rescue RunControl::Failure, RuntimeError
  return
else
  raise "Expected rejection"
end

Dir.mktmpdir do |dir|
  model = Series::MODEL
  cell = { "cell_id" => QuotaContinuation::DEADLINE_CELL, "rep" => 1, "task" => "ft-entropy-sweep",
    "mode" => "mode6-critic", "mode_num" => 6, "block_order" => 1 }
  config = Struct.new(:agent_name, :models, :revision, :digest).new(cell["mode"], [model], nil, "profile")
  task = Ticket.new(cell["task"], config)
  inputs = { "series" => QuotaContinuation::ORIGINAL, "profile" => "profile", "agy" => "1.6.4",
    "tasks" => { task.name => task.digest }, "code" => { "lib/submission.rb" => "synthetic" } }
  cells = (1..102).map { |i| cell.merge("cell_id" => "fake-#{i}", "task" => "fake-#{i}") } << cell
  plan = { "inputs" => inputs, "cells" => cells, "total" => 360, "model" => model }
  base = Results.cell_dir(dir, cell)
  path = "#{base}/attempt-001"
  source = Lemans::Result.from_task(task, model:, index: 1)
  source.started_at = Time.now.utc
  source.failed!(:agent_error, "interrupted", usage: Lemans::Result::Usage.new(100, 30, 20, 3, nil, 0))
  source.finished_at = Time.now.utc
  store = Series::AttemptStore.new(path)
  store.setup
  store.save(source)
  folder = "#{path}/#{model}/#{source.id}"
  write = ->(name, value) { File.write("#{folder}/#{name}.json", JSON.generate(value)) }
  File.write("#{path}/attempt.json", JSON.generate(cell.merge(series: "before", action: "start")))
  File.write("#{folder}/agent.patch", "")
  stream = [{ event: "init", conversation_id: "fake" }, { event: "result",
    result: { conversation_id: "fake", status: "ERROR", finished_reason: "interrupted" } }]
  write.call("agent.result", { outcome: "agent_error", exit_code: 124, conversation_id: "fake",
    streams: [stream], transcript: [], subagents: {} })
  write.call("mode_meta", { task: task.name, mode_name: cell["mode"], mode_number: 6, cli_version: "1.6.4",
    models: [model], tampered_files: [] })
  write.call("critic", { status: "skipped_initial_error" })
  write.call("phases", { solver: "agent_error", budget_s: 5400, elapsed_s: 5402,
    intervals: [{ phase: "agent", start_s: 0, duration_s: 5400 }] })
  write.call("delivery", [])
  write.call("timeout_quota", [{ phase: "solver", decision: "ambiguous" }])
  File.write("#{path}/saved.json", JSON.generate(Series.receipt(folder, source.id)))
  sha = Digest::SHA256.file("#{path}/saved.json").hexdigest
  registration = { "solver_deadline" => { "prior_series" => "before", "interrupted_receipt_sha256" => sha },
    "model" => model, "continuation_series" => "after" }
  QuotaContinuation.define_singleton_method(:registration) { registration }
  reload = -> { Series::History.new({ runs_dir: dir, max_quota_retries: 3, csv_out: "#{dir}/export.csv" }, plan) }
  original = Series.files(path, ["**/*"])
  raise if QuotaContinuation.historical_deadline?(plan, cells.first, path)
  registration["solver_deadline"]["interrupted_receipt_sha256"] = "wrong"
  rejected { reload.call.next_attempt(cell) }
  registration["solver_deadline"]["interrupted_receipt_sha256"] = sha
  File.write("#{folder}/agent.patch", "changed")
  rejected { reload.call }
  File.write("#{folder}/agent.patch", "")
  control = Object.new
  def control.event(*) = nil
  [true, false].each do |failure|
    Thread.current[:fail_grade] = failure
    op, number, from, prior = reload.call.next_attempt(cell)
    raise unless op == :reverify && number == (failure ? 2 : 3)
    out = format("%s/attempt-%03d", base, number)
    Dir.mkdir(out)
    File.write("#{out}/attempt.json", JSON.generate(cell.merge(series: "after", action: "reverify", parent_trial: prior["trial"])))
    Series.perform(model, task, out, op, from, prior, control, nil)
  end
  history = reload.call
  raise unless history.next_attempt(cell).first == :done && history.stats[:modes].sum == 1
  history.export
  rows = CSV.read("#{dir}/export-attempts.csv", headers: true)
  raise unless rows["outcome"] == %w[agent_error verifier_error agent_timeout] && rows["input_tokens"].compact.size == 1
  raise unless Series.files(path, ["**/*"]) == original
  copy = Dir["#{base}/attempt-003/*/*"].fetch(0)
  File.write("#{copy}/agent.patch", "changed after recovery")
  rejected { QuotaContinuation.verify_deadline_source!(copy) }
  puts "Only pinned work graded, verifier failure retried without the solver, one grade and one usage record"
end
