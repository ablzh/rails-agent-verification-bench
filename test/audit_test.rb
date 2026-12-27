# frozen_string_literal: true

require "bundler/setup"
require "tmpdir"
require_relative "../lib/audit"

TRACE = []
WARNING = { "rule" => "example", "message" => "check association", "path" => "app/a.rb", "line" => 3 }.freeze
DB = { "method" => "live_test_read_only", "ready" => true, "databases" => { "primary" => { "structure" => "schema" } } }.freeze

def scan(name, findings)
  { "checker" => name, "scope" => "project", "ok" => findings.empty?, "findings" => findings }
end

def Replay.checks(task, contents, names: CHECKERS, from_schema: false, declarations: {})
  TRACE << [contents, names, from_schema, declarations]
  raise Interrupt if Thread.current[:interrupt] && contents == "draft"
  rows = names.map do |name|
    issues = contents == "draft" && name == (names == ["sorbet"] ? "sorbet" : "rubocop_rails") ? [WARNING] : []
    issues = [WARNING] if from_schema && contents == "draft"
    scan(name, issues)
  end
  { status: "measured", checkers: rows, database: from_schema ? DB : DB.merge("databases" => {}) }
end

def Replay.visible(task, patch)
  TRACE << ["visible", patch]
  { status: "measured", visible_exit: 0 }
end

def Replay.grade(task, patch)
  TRACE << ["grade", patch]
  { status: "measured", reward: 0.5, visible_exit: 0 }
end

def fixture(mode, identical: false, schema: false, evidence: true)
  Dir.mktmpdir do |dir|
    TRACE.clear
    task = Struct.new(:name, :digest, :config).new("test", "t", Struct.new(:digest).new("p"))
    File.write("#{dir}/agent.patch", "final")
    File.write("#{dir}/result.json", JSON.generate(trial: "trial", task: "test", task_digest: "t",
      profile_digest: "p", reward: 1.0, outcome: { scored: true }))
    File.write("#{dir}/mode_meta.json", JSON.generate(mode_number: mode, tampered_files: []))
    File.write("#{dir}/evidence.json", JSON.generate(visible_exit: 0))
    File.write("#{dir}/checks.json", JSON.generate(checks: {}))
    FileUtils.mkdir_p("#{dir}/hooks/snapshots")
    Dir.mkdir("#{dir}/verify")
    first = identical ? "final" : "draft"
    if mode == 6
      File.write("#{dir}/critic_initial.patch", first)
      File.write("#{dir}/critic.json", JSON.generate(patch_sha256: Digest::SHA256.hexdigest(first), verdict: "objections"))
    else
      File.write("#{dir}/first.patch", first)
      File.write("#{dir}/final.patch", "final")
      File.write("#{dir}/phases.json", JSON.generate(first: "a", final: identical ? "a" : "b", reason: identical ? "clean" : "findings"))
      File.write("#{dir}/types.json", JSON.generate(user_rbi: {})) if mode == 3
      names = mode == 3 ? ["sorbet"] : Replay::CHECKERS
      [["a", first, "first"], ["b", "final", "final"]].each do |id, patch, phase|
        next if id == "b" && identical
        rows = names.map do |name|
          issue = (name == "rubocop_rails" || name == "sorbet" || (schema && name == "database_consistency")) && patch == "draft"
          row = scan(name, issue ? [WARNING] : [])
          if name == "sorbet"
            row["coverage"] = { "covered" => 1, "applicable" => 1, "rbi" => "fresh",
              "changed" => { "app/a.rb" => { "sigil" => id == "a" ? "true" : nil } }, "levels" => { "app/a.rb" => "true" } }
          end
          row
        end
        File.write("#{dir}/verify/#{id}.patch", patch)
        event = { snapshot_id: id, phase:, patch_sha256: Digest::SHA256.hexdigest(patch),
          checkers: rows, unchanged_during_check: true, database: (DB if evidence) }
        File.open("#{dir}/verify/events.jsonl", "a") { |f| f.puts JSON.generate(event) }
      end
    end
    yield dir, task
  end
end

[4, 5].each do |mode|
  fixture(mode, schema: true) do |dir, task|
    info = Audit.new(dir, task:).run
    pair = info.fetch(:submissions)
    raise unless pair[:first]["all"]["count"] == 2 && pair[:final]["all"]["count"] == 0
    raise unless info[:database_replays].fetch("first")[:matched]
    raise unless TRACE.count { |call| call[0] == "visible" } == 1 && !TRACE.any? { |call| call[0] == "grade" }
    raise unless info[:final][:checkers].size == 4 && Results.read("#{dir}/result.json")["reward"] == 1
  end
  fixture(mode, schema: true, evidence: false) do |dir, task|
    info = Audit.new(dir, task:).run
    raise unless info[:submissions][:first]["database_consistency"]["state"] == "unknown"
    raise if TRACE.any? { |call| call[2] }
  end
  fixture(mode, identical: true) do |dir, task|
    info = Audit.new(dir, task:).run
    raise unless TRACE.size == 1 && info[:submissions][:first]["all"]["state"] == "clean" &&
      info[:submissions][:final]["all"]["state"] == "clean"
  end
end
puts "Batch and Hooks schema observations require matching evidence. Identical endpoints reuse one measurement"

fixture(3) do |dir, task|
  info = Audit.new(dir, task:).run
  raise unless info[:type_changes].any? { |change| change[:kind] == "sigil_removed" } &&
    info[:submissions][:final]["sorbet"]["state"] == "suppression_risk"
end
fixture(5) do |dir, task|
  before = Audit.new(dir, task:).run[:submissions]
  6.times do |i|
    rows = [scan("rubocop_rails", [WARNING.merge("line" => i.zero? ? 1 : 2)]), scan("brakeman", [])]
    File.open("#{dir}/hooks/events.jsonl", "a") do |file|
      file.puts JSON.generate(event: "diagnostic_generated", phase: "hook", snapshot_id: "h#{i}", checkers: rows)
    end
  end
  info = Audit.new(dir, task:).run
  raise unless before == info[:submissions] && info[:observations].count { |r| r[:phase] == "hook" && r[:count] == 1 } == 6
end
puts "Repeated displays leave the endpoint comparison unchanged. Removed sigils remain observable"

[true, false].each do |same|
  fixture(6, identical: same) do |dir, task|
    info = Audit.new(dir, task:).run
    raise unless TRACE.count { |call| call[0] == "grade" } == (same ? 0 : 1)
    raise unless info[:critic_initial_reward] == (same ? 1.0 : 0.5) && info[:critic_final_reward] == 1.0
  end
end
puts "Only a distinct critic draft gets a separate closed grade"

fixture(4) do |dir, task|
  audit = ->(env = "env") { Audit.save(dir, task:, environment: env) }
  Thread.current[:interrupt] = true
  begin
    audit.call
    raise "Expected interrupt"
  rescue Interrupt
    raise if File.file?("#{dir}/audit.json")
  ensure
    Thread.current[:interrupt] = false
  end
  TRACE.clear
  raise unless audit.call[:status] == "measured" && TRACE.none? { |x| x.first == "final" }
  TRACE.clear
  before = File.binread("#{dir}/audit.json")
  raise unless audit.call[:status] == "measured" && TRACE.empty?
  %w[environment verify/a.patch verify/events.jsonl phases.json types.json audit.json].each do |name|
    path = "#{dir}/#{name}"
    original = File.binread(path) if File.file?(path)
    begin
      if name == "audit.json"
        File.write(path, before.sub('"total_new_findings": 0', '"total_new_findings": 1'))
      elsif name != "environment"
        File.open(path, "a") { |f| f.puts }
      end
      audit.call(name == "environment" ? "other" : "env")
      raise "Reused mismatched #{name}"
    rescue RuntimeError => e
      raise unless e.message.include?("Stale or damaged audit")
    ensure
      original ? File.binwrite(path, original) : FileUtils.rm_f(path)
      original = nil
    end
  end
  raise unless TRACE.empty? && File.binread("#{dir}/audit.json") == before
end
puts "Interrupted audit resumed and changed inputs, snapshots, RBI and output rejected"
