# frozen_string_literal: true

require "bundler/setup"
require "tmpdir"
require_relative "../lib/audit"

# The offline container boundary records which external tools would run.
class Sandbox
  attr_reader :patch
  def initialize(patch) = @patch = patch
  def restore_baseline!(*) = nil
  def exec!(command, **)
    @migrated = case command
    when "RAILS_ENV=test bin/rails db:migrate" then :migration
    when "bin/rails db:test:prepare" then :schema
    else raise "Unexpected replay command"
    end
  end
  def preparation = @migrated
  def exec(*)
    TRACE << [patch, "visible"]
    Struct.new(:exit_code).new(0)
  end
end

TRACE = []
WARNING = Findings.entry("Example", "app/models/item.rb", 42, "Example warning")
OTHER = Findings.entry("Other", "test/models/item_test.rb", 9, "Unrelated warning")
def Replay.with_submission(task, contents)
  env = Sandbox.new(contents)
  yield env, env
end
def CheckEnvironment.install(*) = nil
def CheckEnvironment.types(env)
  TRACE << [env.patch, "types"]
end
def CheckEnvironment.run(env, names)
  raise "Empty checker invocation" if names.empty?
  names.map do |name|
    prefix = { migration: "", schema: "schema:", nil => "hook:" }.fetch(env.preparation)
    TRACE << [env.patch, prefix + name]
    findings = env.patch == "final" ? [] : [WARNING]
    findings = [OTHER] if env.patch == "other warning"
    findings = [WARNING, OTHER] if env.patch == "two warnings"
    findings = [WARNING.merge("line" => 51)] if env.patch == "moved warning"
    if name == "database_consistency" && env.patch == "schema draft" && env.preparation == :migration
      findings = []
    end
    if name == "database_consistency" && env.preparation == :schema
      findings = [WARNING, WARNING] if env.patch == "different draft"
      findings = [OTHER] if env.patch == "migration only"
      raise "Schema preparation failed" if env.patch == "broken"
    end
    findings = [] if env.patch == "different draft" && env.preparation == :migration
    { "checker" => name, "ok" => findings.empty?, "findings" => findings }
  end
end

def fixture(mode = 4)
  Dir.mktmpdir do |dir|
    TRACE.clear
    verifier = Struct.new(:restore_paths, :timeout).new(["bin"], 60)
    task = Struct.new(:name, :digest, :config, :verifier).new("test", "t", Struct.new(:digest).new("p"), verifier)
    File.write("#{dir}/agent.patch", "final")
    File.write("#{dir}/result.json", JSON.generate(trial: "trial", task: "test", task_digest: "t", profile_digest: "p",
                                                   reward: 1.0, outcome: { scored: true }))
    File.write("#{dir}/mode_meta.json", JSON.generate(mode_number: mode, tampered_files: [],
                                                     verify_delivered_ids: ["a"], delivered_ids: ["hook1"]))
    File.write("#{dir}/evidence.json", JSON.generate(visible_exit: 0))
    FileUtils.mkdir_p("#{dir}/hooks/snapshots")
    Dir.mkdir("#{dir}/verify")
    yield dir, task
  end
end

def warning(dir, id, names, patch: "draft", hook: false, findings: [WARNING])
  fields = { patch_sha256: Digest::SHA256.hexdigest(patch) }
  if hook
    file = "hooks/snapshots/#{id}.patch"
    event = fields.merge(event: "diagnostic_generated", diag_id: id, findings:)
  else
    file = "verify/#{id}.patch"
    failed = names.map { |name| { checker: name, ok: false, findings: } }
    event = fields.merge(snapshot_id: id, ok: false, checkers: failed, unchanged_during_check: true)
  end
  File.write("#{dir}/#{file}", patch)
  File.open("#{dir}/#{hook ? 'hooks' : 'verify'}/events.jsonl", "a") { |f| f.puts JSON.generate(event) }
end

fixture do |dir, task|
  warning(dir, "a", %w[rubocop_rails database_consistency])
  warning(dir, "b", %w[rubocop_rails])
  warning(dir, "c", %w[database_consistency archspec])
  info = Audit.new(dir, task:).run
  raise unless info[:status] == "measured" && info[:interventions].size == 5
  raise unless info[:interventions].select { |row| row[:confirmed] }.map { |row| row[:id] } == %w[a a]
  raise unless info[:interventions].all? { |row| row[:reproduced] }
  raise TRACE.inspect unless TRACE.select { |patch, _| patch == "draft" }.map(&:last).sort ==
    %w[archspec database_consistency rubocop_rails visible]
  raise unless TRACE.count { |patch, _| patch == "final" } == 4
  File.write("#{dir}/verify/b.patch", "changed")
  info = Audit.new(dir, task:).run
  raise "Cache hid a bad snapshot" unless info[:status] == "unknown" && !info[:interventions][2][:reproduced]
end

fixture(3) do |dir, task|
  warning(dir, "a", ["sorbet"])
  raise unless Audit.new(dir, task:).run[:status] == "measured"
  raise TRACE.inspect unless TRACE.select { |patch, _| patch == "draft" }.map(&:last).sort == %w[sorbet types visible]
  raise unless TRACE.count { |patch, _| patch == "final" } == 6
end

fixture(5) do |dir, task|
  %w[hook1 hook2].each { |id| warning(dir, id, [], hook: true) }
  rows = Audit.new(dir, task:).run[:interventions]
  raise unless rows.map { |r| r[:classification] } == %w[solved unknown]
  raise unless rows.map { |r| r[:finding_cleared] } == [true, nil]
  raise TRACE.inspect unless TRACE.count(["draft", "hook:rubocop_rails"]) == 1 && TRACE.count(["draft", "visible"]) == 1
end

puts "Selective replay, duplicate snapshots, per-event delivery and digest validation passed"

# A separate warning from the same tool must not hide the original fix.
{ 3 => "sorbet", 4 => "database_consistency", 5 => "rubocop_rails" }.each do |mode, checker|
  fixture(mode) do |dir, task|
    warning(dir, mode == 5 ? "hook1" : "a", [checker], hook: mode == 5)
    File.write("#{dir}/agent.patch", "other warning")
    info = Audit.new(dir, task:).run
    row = info.fetch(:interventions).fetch(0)
    raise "Mode #{mode} lost a fix" unless row[:classification] == "solved" && row[:beyond_green]
    raise unless row.values_at(:finding_cleared, :checker_clean, :trial_solved) == [true, false, true]
    raise "Changed final scan" unless info[:total_new_findings] == 4
  end

  fixture(mode) do |dir, task|
    warning(dir, mode == 5 ? "hook1" : "a", [checker], hook: mode == 5,
            patch: "two warnings", findings: [WARNING, OTHER])
    File.write("#{dir}/agent.patch", "moved warning")
    rows = Audit.new(dir, task:).run.fetch(:interventions)
    raise "Counted a line move as a fix" unless rows.map { |r| r[:classification] } == %w[did_nothing solved]
    raise unless rows.map { |r| r[:finding_cleared] } == [false, true] && rows.none? { |r| r[:checker_clean] }
  end
end

fixture(5) do |dir, task|
  warning(dir, "hook1", [], hook: true)
  row = -> { Audit.new(dir, task:).run.fetch(:interventions).first }
  result = Results.read("#{dir}/result.json")
  File.write("#{dir}/result.json", JSON.generate(result.merge("reward" => 0.0)))
  raise "Finding clearance changed a grade" unless row.call.values_at(:finding_cleared, :checker_clean,
    :trial_solved, :classification, :beyond_green) == [true, true, false, "unresolved", false]
  File.write("#{dir}/evidence.json", JSON.generate(visible_exit: 1))
  raise unless row.call.values_at(:classification, :beyond_green) == ["broke", false]
  File.write("#{dir}/evidence.json", JSON.generate(visible_exit: 0))
  File.write("#{dir}/result.json", JSON.generate(result))
  meta = Results.read("#{dir}/mode_meta.json")
  File.write("#{dir}/mode_meta.json", JSON.generate(meta.merge("tampered_files" => ["config"])))
  raise "Suppression counted as clearance" unless row.call.values_at(:classification, :finding_cleared) == ["silenced", nil]
end
puts "Finding clearance, final checker status and trial success are separate for Hooks, Batch and Sorbet"

def command_step(command, output)
  { event: "step_update", step_update: { state: "DONE", step_type: "tool", tool_name: "run_command",
    tool_info: { parameters: { "CommandLine" => command }, output: } } }
end

def batch_trace(dir, id: "a", prepare: "bin/rails test test/models/item_test.rb")
  steps = [command_step(prepare, "Command exited with code 0.\n\nCommand output:\n2 runs, 3 assertions, 0 failures, 0 errors, 0 skips\n"),
           command_step("bin/verify", "Duration: 1s\nCommand exited with code 1.\n\nCommand output:\n[Verification #{id}]\r\n")]
  File.write("#{dir}/agent.result.json", JSON.generate(streams: [steps]))
end

fixture do |dir, task|
  warning(dir, "a", %w[database_consistency rubocop_rails], patch: "schema draft")
  batch_trace(dir)
  info = Audit.save(dir, task:, environment: "isolated")
  raise "Lost the Batch warning after a test schema load" unless info[:status] == "measured"
  raise unless info[:interventions].map { |r| r[:classification] } == %w[solved solved]
  raise unless info[:total_new_findings].zero? && info[:final][:checkers].size == 4
  evidence = info.fetch(:database_replays).fetch("a")
  raise unless evidence[:migrated]["findings"].empty? && evidence[:draft][:checkers].first["findings"] == [WARNING] &&
    evidence[:final][:checkers].first["findings"].empty? && evidence[:matched]
  raise unless TRACE.select { |_, name| name.start_with?("schema:") } ==
    [["schema draft", "schema:database_consistency"], ["final", "schema:database_consistency"]]
  batch_trace(dir, id: "other")
  begin
    Audit.save(dir, task:, environment: "isolated")
    raise "Cached evidence survived a transcript change"
  rescue RuntimeError => error
    raise unless error.message.include?("Stale or damaged audit")
  end
end

fixture do |dir, task|
  warning(dir, "a", ["database_consistency"], patch: "schema draft")
  [nil, { id: "other" }, { prepare: "bin/rails db:migrate" }, { prepare: "echo bin/rails test" }].each do |opts|
    batch_trace(dir, **opts) if opts
    info = Audit.new(dir, task:).run
    raise "Speculative replay" unless info[:status] == "unknown" &&
      TRACE.none? { |_, name| name.start_with?("schema:") }
  end
  batch_trace(dir, prepare: "bin/rails db:test:prepare")
  File.write("#{dir}/agent.patch", "schema draft")
  info = Audit.new(dir, task:).run
  raise "Unchanged patch counted as a fix" unless info[:interventions].first[:classification] == "did_nothing"
  raise unless info[:interventions].first.values_at(:finding_cleared, :checker_clean) == [false, false]
  raise unless TRACE.count(["schema draft", "schema:database_consistency"]) == 1
  File.write("#{dir}/agent.patch", "migration only")
  row = Audit.new(dir, task:).run[:interventions].first
  raise "Ignored a match in the migrated database" unless row[:finding_cleared] == false
  File.write("#{dir}/agent.patch", "other warning")
  row = Audit.new(dir, task:).run[:interventions].first
  raise unless row.values_at(:classification, :finding_cleared, :checker_clean) == ["solved", true, false]
  File.write("#{dir}/agent.patch", "broken")
  info = Audit.new(dir, task:).run
  raise "Missing final evidence accepted" unless info[:status] == "unknown" &&
    info[:interventions].first.values_at(:classification, :finding_cleared) == ["unknown", nil]
end

fixture do |dir, task|
  warning(dir, "a", ["database_consistency"], patch: "different draft")
  batch_trace(dir)
  info = Audit.new(dir, task:).run
  raise "Inexact schema replay accepted" unless info[:status] == "unknown" &&
    !TRACE.include?(["final", "schema:database_consistency"])
end
puts "Evidence-gated Batch replay preserves both database observations and refuses ambiguous matches"

fixture do |dir, task|
  warning(dir, "a", %w[rubocop_rails])
  audit = ->(env = "env") { Audit.save(dir, task: task, environment: env) }
  # Simulate an interruption just before the pre-fix tool starts.
  Sandbox.class_eval do
    alias_method :migrate, :exec!
    def exec!(...)
      raise Interrupt if patch == "draft"
      migrate(...)
    end
  end
  begin
    audit.call
    raise "Fixture did not interrupt"
  rescue Interrupt
    raise if File.file?("#{dir}/audit.json")
  ensure
    Sandbox.class_eval { alias_method :exec!, :migrate }
  end
  TRACE.clear
  raise unless audit.call[:status] == "measured"
  raise "Completed measurements ran again" unless TRACE == [["draft", "rubocop_rails"]]
  TRACE.clear
  out = "#{dir}/audit.json"
  before = File.binread(out)
  raise "Completed audit was repeated" unless audit.call[:status] == "measured" && TRACE.empty?
  ["environment", "snapshot", "log", "output"].each do |change|
    patch = "#{dir}/verify/a.patch"
    log = "#{dir}/verify/events.jsonl"
    originals = [patch, log, out].to_h { |p| [p, File.binread(p)] }
    case change
    when "snapshot" then File.write(patch, "different")
    when "log" then File.open(log, "a") { |f| f.puts }
    when "output" then File.write(out, before.sub('"total_new_findings": 0', '"total_new_findings": 1'))
    end
    begin
      audit.call(change == "environment" ? "other" : "env")
      raise "Reused mismatched #{change}"
    rescue RuntimeError => e
      raise unless e.message.include?("Stale or damaged audit")
    ensure
      originals.each { |path, bytes| File.binwrite(path, bytes) }
    end
  end
  raise unless TRACE.empty? && File.binread(out) == before
end
puts "Interrupted audit resumed and stale or damaged cache refused without resampling"
