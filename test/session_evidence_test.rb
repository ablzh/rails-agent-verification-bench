# frozen_string_literal: true

require_relative "../lib/series"
model = Series::MODEL
response = { "type" => "PLANNER_RESPONSE", "step_index" => 1, "model" => model,
  "input_tokens" => 10, "cache_read_tokens" => 20, "output_tokens" => 5 }
[5, 6].each do |count|
  children = count.times.to_h { |i| ["child-#{i}", { "transcript" => [response.dup] }] }
  raw = { "conversation_id" => "root", "model" => model, "billed_cost_usd" => 0,
    "transcript" => [response.merge("thinking_tokens" => 45)], "streams" => [[]], "subagents" => children }
  usage = JSON.parse(JSON.generate(AntigravityAgent::Trajectory.new(raw).result_usage))
  raw["usage"] = usage
  raise usage.inspect unless usage["input_tokens"] == 30*(1 + count) && usage["steps"] == count + 1
  data = SessionEvidence.summary([raw])
  raise data.inspect unless data["thinking_tokens"].nil? && data["known_thinking_tokens"] == 45 &&
    data["missing_thinking_sessions"] == count && data["input_tokens"] == 30*(1 + count)
  raw["usage"]["thinking_tokens"] = 45
  raise "Partial counter passed" if SessionEvidence.summary([raw])["thinking_tokens"]
  SessionEvidence.models!([raw], model)
  children.values.last["transcript"].first["model"] = "wrong"
  begin
    SessionEvidence.models!([raw], model)
    raise "Child was not checked"
  rescue RuntimeError => e
    raise unless e.message.include?("Wrong response model")
  end
end
puts "Five and six child sessions included exactly once, partial counters and model mismatch detected"

Dir.mktmpdir do |dir|
  write = ->(name, data) { File.write("#{dir}/#{name}.json", JSON.generate(data)) }
  initial = { "conversation_id" => "a", "streams" => [[{ "event" => "init" }]], "transcript" => [response] }
  patch = "draft"
  sha = Digest::SHA256.hexdigest(patch)
  text = "check all lines"
  final = initial.merge("streams" => [*initial["streams"], []],
    "transcript" => [response, { "type" => "USER_INPUT", "content" => text }, response])
  write.call("phases", budget_s: 5400, elapsed_s: 50, solver: "completed", initial: SessionEvidence.prefix(initial),
    revision_start: 1, revision: "completed", delivered: true, reason: "findings",
    intervals: %w[agent first_check revision final_check].map.with_index { |phase, i| { phase:, start_s: i * 10, duration_s: 10 } },
    first: "a", final: "b", first_sha256: sha, final_sha256: sha)
  write.call("agent.result", final)
  write.call("delivery", [])
  File.write("#{dir}/revision.log", "log")
  File.write("#{dir}/feedback.txt", text)
  Dir.mkdir("#{dir}/verify")
  %w[a b].zip(%w[first final]).each do |id, phase|
    File.write("#{dir}/#{phase}.patch", patch)
    File.write("#{dir}/verify/#{id}.patch", patch)
    File.open("#{dir}/verify/events.jsonl", "a") do |f|
      f.puts JSON.generate(snapshot_id: id, unchanged_during_check: true, phase:, patch_sha256: sha,
        checkers: [{ checker: "sorbet", findings: [] }])
    end
  end
  verify = -> { SessionEvidence.verify_phases!(dir, 3, model) }
  verify.call
  original = JSON.parse(File.read("#{dir}/phases.json"))
  [%w[agent revision first_check final_check], %w[agent first_check revision final_check]].each_with_index do |order, i|
    rows = original.fetch("intervals").zip(order).map { |item, name| item.merge("phase" => name) }
    rows.last["start_s"] = 1 if i == 1
    write.call("phases", original.merge("intervals" => rows))
    rejected = begin
      verify.call
      false
    rescue RuntimeError
      true
    end
    raise "Reordered or overlapping phases accepted" unless rejected
  end
  write.call("phases", original)
  ["different id", "edited history", "truncated feedback", "lost patch"].each do |change|
    variant = Marshal.load(Marshal.dump(final))
    case change
    when "different id" then variant["conversation_id"] = "b"
    when "edited history" then variant["transcript"].first["model"] = "other"
    when "truncated feedback" then variant["transcript"][1]["content"] = text.chop
    when "lost patch" then File.unlink("#{dir}/verify/b.patch")
    end
    write.call("agent.result", variant)
    rejected = begin
      verify.call
      false
    rescue RuntimeError, KeyError, Errno::ENOENT
      true
    end
    raise change unless rejected
  end
end
puts "Revision identity, first transcript, complete user input and snapshot hashes enforced"

rows = [{ "started_at" => 100, "timestamp" => 105 }, { "started_at" => 103, "timestamp" => 111 }]
raise unless ProcessMetrics.union_duration(rows) == 11
raise if ProcessMetrics.union_duration(rows + [{}])
puts "Overlapping check intervals counted once, missing time kept unknown"

item = { "receipts" => [{ "session" => "root", "index" => 2, "channel" => "GENERIC", "at" => "2026-01-01T12:00:00Z" }] }
first = { "first_at" => "2026-01-01T12:00:00.510Z" }
ProcessMetrics.delivery_time([item], first, [])
raise "Second-level timestamp claimed an ordering" if item["receipts"].first.key?("before_first")
first["initial"] = { "transcripts" => { "root" => [2, "hash"] } }
ProcessMetrics.delivery_time([item], first, [])
raise "Late receipt credited to initial solver" unless item.dig("receipts", 0, "before_first") == false
puts "Restored transcript boundary overrides rounded receipt timestamps"
