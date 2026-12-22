# frozen_string_literal: true

# Synthetic records only. No solver, model, Docker or real submissions.
require "bundler/setup"
require "open3"
require_relative "../analysis/blind_review/evidence"
require_relative "../analysis/blind_review/source"

def rejects(pattern)
  yield
rescue StandardError => e
  raise unless pattern.match?(e.message)
else
  raise "Expected a failure matching #{pattern}"
end

def schedule
  cells = BlindReview::TASKS.product(BlindReview::MODES, [1, 2, 3]).map do |task, mode, rep|
    { "cell_id" => "r#{rep}__#{task}__#{mode}", "task" => task, "mode" => mode, "rep" => rep,
      "mode_num" => BlindReview::MODES.index(mode) + 1 }
  end
  { "cells" => cells, "inputs" => { "series" => "private-series" }, "seed" => 295, "reps" => 3, "total" => cells.size }
end

class SyntheticSource
  attr_reader :plan

  def initialize(plan)
    @plan = plan
  end

  def submission(cell)
    index = plan["cells"].index(cell)
    meta = { "trial" => "hidden-trial-#{index}" }
    diff = <<~DIFF
      diff --git a/app/item.rb b/app/item.rb
      --- a/app/item.rb
      +++ b/app/item.rb
      @@ -1 +1 @@
      -old
      +new
    DIFF
    case index
    when 0 then return [{ "excluded" => "missing" }, nil]
    when 1 then diff = ""
    when 2 then diff += "+# gemini-helium-xhigh\n"
    when 3 then diff += "+# #{cell["cell_id"]}\n"
    when 4 then diff = diff.gsub("app/item.rb", "../secret")
    when 5 then diff += ("x" * BlindReview::MAX_INPUT_BYTES)
    when 6 then diff += "GIT binary patch\n"
    when 7 then diff = diff.gsub("app/item.rb", "AGENTS.md")
    when 8 then diff += "+# hidden-trial-8\n"
    end
    [meta.merge("patch_sha256" => Digest::SHA256.hexdigest(diff)), diff]
  end

  def context(_task, _paths)
    ["Original ticket", { "app/item.rb" => "old", "solution.patch" => "SECRET", "routes.rb" => "not edited" }]
  end
end

def candidate
  { "path" => "app/item.rb", "line" => 1, "severity" => "high", "kind" => "defect", "category" => "regression",
    "trigger" => "older record", "expected" => "preserve", "observed" => "missing", "impact" => "data loss",
    "verification" => "read after migration" }
end

def report(id)
  { "case_id" => id, "status" => "reviewed", "notes" => "", "possible_unmasking" => false, "findings" => [candidate] }
end

class StubReviewer < BlindReview::Subscription
  def initialize(role, model)
    @harness, @model, @version = BlindReview::HARNESS.fetch(role), model, "0.0.1"
  end

  def session(packet)
    raise "Unexpected data crossed boundary" if JSON.generate(packet).match?(/SECRET|hidden-trial|private-series|mode[1-6]-/)
    yield [80, 60]
    response("test", { "input_tokens" => 10, "output_tokens" => 3 }, report(packet.fetch("case_id")))
  end
end

plan = schedule
assigned = BlindReview.assignment(plan, "main")
raise unless assigned == BlindReview.assignment(plan.merge("cells" => plan["cells"].reverse), "main")
[[360, "primary"], [60, "repeat"], [24, "human"]].each do |n, role|
  rows = plan["cells"].select { |c| assigned.fetch(c["cell_id"]).include?(role) }
  raise "Unbalanced #{role}" unless rows.length == n && rows.map { |c| c["mode"] }.tally.values.uniq == [n / 6] &&
    rows.map { |c| c["rep"] }.tally.values.uniq == [n / 3] && rows.map { |c| c["task"] }.uniq.length == 20
end
raise if assigned.values.any? { |roles| roles.include?("human") && !roles.include?("repeat") }
rejects(/duplicate/) { BlindReview.assignment(plan.merge("cells" => plan["cells"].drop(1)), "main") }
rejects(/Scope/) { BlindReview.assignment(plan, "pilot") }
rejects(/Scope/) { BlindReview.assignment(plan.merge("pilot" => BlindReview::TASKS.first), "main") }

Dir.mktmpdir do |dir|
  root = "#{dir}/test"
  options = [root, SyntheticSource.new(plan), "main", "gpt-test"]
  batch = BlindReview::Batch.prepare(*options)
  rejects(/new batch/) { BlindReview::Batch.prepare(*options) }
  expected = { "pending" => 351, "missing" => 1, "empty_patch" => 1, "unsupported_patch" => 2,
    "masking_risk" => 4, "over_budget" => 1 }
  raise batch.status.to_s unless batch.status["primary"] == expected
  raise unless batch.roles == %w[primary repeat human]
  rejects(/not enabled/) { batch.reviewer("claude") }
  others = BlindReview::Batch.prepare("#{dir}/extra", *options.drop(1), gemini: "gemini-test", claude: "claude-test")
  raise unless others.roles == BlindReview::ROLES && others.index["rows"].all? do |r|
    r["assigned"].include?("repeat") == r["assigned"].include?("gemini") &&
      r["assigned"].include?("gemini") == r["assigned"].include?("claude")
  end
  jobs = batch.roles.flat_map { |role| batch.jobs(role) }
  raise unless jobs.map { |j| j["id"] }.uniq.size == jobs.length
  jobs.each do |job|
    payload = batch.packet(job)
    raise unless payload.keys.sort == %w[base_files case_id patch ticket] && payload["base_files"] == { "app/item.rb" => "old" }
    raise if JSON.generate(payload).match?(/SECRET|hidden-trial|private-series|mode[1-6]-/)
  end
  target = batch.jobs("human").first
  id = target.fetch("id")
  packet = batch.packet(target)
  rejects(/report/) { batch.validate!(packet, report("foreign")) }
  rejects(/report/) { batch.validate!(packet, report(id).merge("score" => 1)) }
  rejects(/outside/) { batch.validate!(packet, report(id).merge("findings" => [candidate.merge("path" => "app/other.rb")])) }
  rejects(/severity/) { batch.validate!(packet, report(id).merge("findings" => [candidate.merge("severity" => "invalid")])) }
  rejects(/report/) { batch.validate!(packet, report(id).merge("status" => "insufficient_context")) }
  rejects(/assigned/) { batch.import_human(report(batch.jobs("primary").first["id"])) }

  primary = StubReviewer.new("primary", "gpt-test")
  control = StubReviewer.new("repeat", "gpt-test")
  rejects(/positive/) { batch.review("primary", 0, client: primary) }
  raise unless batch.review("primary", 1, client: primary) == 1 && batch.status["primary"]["pending"] == 350
  fails = StubReviewer.new("repeat", "gpt-test")
  def fails.session(_packet)
    yield [90]
    raise "Simulated interruption"
  end
  rejects(/Simulated interruption/) { batch.review("repeat", 1, client: fails) }
  raise unless batch.review("repeat", 1, client: control) == 1 &&
    batch.status["repeat"].values_at("interrupted", "reviewed") == [1, 1]
  low = StubReviewer.new("repeat", "gpt-test")
  def low.session(_packet)
    yield [80]
    raise BlindReview::Paused, "Low quota"
  end
  counts = batch.status
  rejects(/Low quota/) { batch.review("repeat", 1, client: low) }
  raise unless counts == batch.status && batch.review("repeat", 1, client: control) == 1
  rejects(/Unexpected harness/) { batch.review("repeat", 1, client: StubReviewer.new("repeat", "gpt-wrong")) }
  def control.version = "0.0.2"
  rejects(/version changed/) { batch.review("repeat", 1, client: control) }
  row = batch.index["rows"].find { |r| r.dig("cases", "human", "id") == id }
  %w[primary repeat].each do |role|
    job = row["cases"].fetch(role)
    next if batch.result(job)
    data = batch.packet(job)
    body = batch.validate!(data, report(job['id']))
    BlindReview.write(batch.report_path(job), { "packet_sha256" => job["sha256"], "report" => body })
  end
  batch.import_human(report(id).merge("findings" => [candidate, candidate.merge("line" => 2)]))
  rejects(/File exists/) { batch.import_human(report(id)) }
  raise unless batch.summary["checks"].empty?
  rejects(/Evidence/) { batch.decide(id, 1, "confirmed", "cause", "") }
  [1, 2].each { |n| batch.decide(id, n, "confirmed", "cause", "independent result") }
  rejects(/File exists/) { batch.decide(id, 1, "confirmed", "cause", "overwrite") }
  summary = batch.summary
  raise unless summary["checks"].length == 1 && summary["checks"].first["targets"].size == 18 &&
    summary["agreement"]["human"]["regression"].values_at("pairs", "agreement", "kappa") == [1, 1.0, nil]
  File.write("#{root}/packets/#{id}.json", "{}")
  rejects(/Packet changed/) { batch.status }
end

# Read a real-format unsuccessful submission, with no Docker or model calls.
Dir.mktmpdir do |dir|
  name = "example"
  task = "#{dir}/tasks/#{name}"
  FileUtils.mkdir_p(task)
  File.write("#{dir}/bench.yml", "version: 1\nenvironment:\n  image: test:1\n")
  File.write("#{task}/instruction.md", "---\nname: example\n---\nTicket\n")
  File.write("#{task}/verification_test.rb", "hidden")
  config = Lemans::Config.load_file(dir)
  cell = { "rep" => 1, "mode" => "mode1-baseline", "task" => name, "mode_num" => 1 }
  model = YAML.safe_load_file("#{BlindReview::ROOT}/versions.yml").dig("runtime", "model")
  schedule = { "cells" => [cell], "model" => model }
  inputs = { "agy" => "fake", "profile" => config.digest, "tasks" => { name => config.tasks.first.digest } }
  inputs["series"] = Digest::SHA256.hexdigest(JSON.generate([schedule, inputs]))
  path = "#{dir}/schedule.json"
  BlindReview.write(path, schedule.merge("inputs" => inputs))
  attempt = "#{dir}/r1/example/mode1-baseline/attempt-001"
  trial = "#{attempt}/#{model}/submission"
  FileUtils.mkdir_p(trial)
  BlindReview.write("#{attempt}/attempt.json", cell.merge("series" => inputs["series"]))
  BlindReview.write("#{trial}/result.json", { "task" => name, "model" => model, "agent" => cell["mode"],
    "trial" => "submission", "outcome" => { "scored" => true }, "reward" => 0, "usage" => { "steps" => 1 },
    "profile_digest" => config.digest, "task_digest" => config.tasks.first.digest })
  BlindReview.write("#{trial}/mode_meta.json", { "models" => [model], "cli_version" => "fake", "task" => name,
    "mode_number" => 1, "mode_name" => cell["mode"], "tampered_files" => [] })
  BlindReview.write("#{trial}/evidence.json", { "visible_exit" => 1 })
  BlindReview.write("#{trial}/agent.result.json", {})
  File.write("#{trial}/agent.patch", "synthetic")
  BlindReview.write("#{trial}/audit.json", { "status" => "measured", "trial" => "submission",
    "patch_sha256" => Digest::SHA256.hexdigest("synthetic") })
  source = BlindReview::Source.new(path, dir, dir)
  raise unless source.submission(cell).last == "synthetic"
  File.write("#{trial}/agent.patch", "substitution")
  rejects(/Stale/) { source.submission(cell) }
  File.write(path, File.read(path).sub("example", "tampered"))
  rejects(/changed series/) { BlindReview::Source.new(path, dir, dir) }
end

cli = File.expand_path("../analysis/blind_review.rb", __dir__)
text, code = Open3.capture2e(RbConfig.ruby, cli, "review", "--batch", "dummy", "--scope", "main", "--role", "primary", "--limit", "1")
raise "Did not require explicit send" unless !code.success? && text.include?("send")
puts "Blind review offline checks passed"
