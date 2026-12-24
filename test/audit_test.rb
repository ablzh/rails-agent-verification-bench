# frozen_string_literal: true

require "bundler/setup"
require "tmpdir"
require_relative "../lib/audit"

# The offline container boundary records which external tools would run.
class Sandbox
  attr_reader :patch
  def initialize(patch) = @patch = patch
  def restore_baseline!(*) = nil
  def exec!(*)
    @migrated = true
  end
  def migrated? = @migrated
  def exec(*)
    TRACE << [patch, "visible"]
    Struct.new(:exit_code).new(0)
  end
end

TRACE = []
WARNING = Findings.entry("Example", "app/models/item.rb", 42, "Example warning")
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
    TRACE << [env.patch, env.migrated? ? name : "hook:#{name}"]
    findings = env.patch == "final" ? [] : [WARNING]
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

def warning(dir, id, names, patch: "draft", hook: false)
  fields = { patch_sha256: Digest::SHA256.hexdigest(patch) }
  if hook
    file = "hooks/snapshots/#{id}.patch"
    event = fields.merge(event: "diagnostic_generated", diag_id: id, findings: [WARNING])
  else
    file = "verify/#{id}.patch"
    failed = names.map { |name| { checker: name, ok: false, findings: [WARNING] } }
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
  raise TRACE.inspect unless TRACE.count(["draft", "hook:rubocop_rails"]) == 1 && TRACE.count(["draft", "visible"]) == 1
end

puts "Selective replay, duplicate snapshots, per-event delivery and digest validation passed"

fixture do |dir, task|
  warning(dir, "a", %w[rubocop_rails])
  audit = ->(env = "env") { Audit.save(dir, task: task, environment: env) }
  # Simulate an interruption just before the pre-fix tool starts.
  Sandbox.class_eval do
    alias_method :migrate, :exec!
    def exec!(*)
      raise Interrupt if patch == "draft"
      migrate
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
