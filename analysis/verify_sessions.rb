#!/usr/bin/env ruby
# frozen_string_literal: true

# Derive per-call machine logs from the pinned native records. Lemans has
# a single agent.log slot, so a resumed session needs a second log name.
require "bundler/setup"
require_relative "../lib/series"

root = File.expand_path(ARGV.fetch(0))
expected_model = Series::MODEL
if File.basename(root) == "runs"
  plan = Results.read(File.join(File.dirname(root), "schedule.json"))
  if plan["pilot"]
    Series.validate_model!(plan)
    expected_model = plan.fetch("model")
  end
end
paths = Dir.glob("#{root}/**/result.json")
abort "No results" if paths.empty?
read = ->(dir, name) { JSON.parse(File.read(File.join(dir, name))) }

def export_events(dir, label, events, timeout: false)
  raise "#{label} is missing initialization" unless events.any? { |e| e["event"] == "init" }
  final = events.reverse.find { |e| e["event"] == "result" }
  raise "#{label} did not complete" unless timeout || final&.dig("result", "status") == "SUCCESS"
  path = File.join(dir, "#{label}.events.jsonl")
  bytes = events.map { |e| JSON.generate(e) + "\n" }.join
  unless File.file?(path)
    File.open(path, "wx", 0o600) { |file| file.write(bytes) }
  end
  raise "Event log changed #{path}" unless File.binread(path) == bytes.b
  { events: events.size, sha256: Digest::SHA256.file(path).hexdigest }
end

paths.each do |file|
  dir = File.dirname(file)
  r = read.call(dir, "result.json")
  raise "Unexpected model for this series" unless r.fetch("model") == expected_model
  unless r.dig("outcome", "scored")
    # Quota and verifier failures can legitimately lack init/result events.
    # Check every surviving response, without adding regrade copies to usage.
    sessions = %w[agent.result.json critic_session.json].filter_map do |name|
      read.call(dir, name) if File.file?("#{dir}/#{name}")
    end
    count = 0
    sessions.each do |session|
      raise "Wrong CLI" unless session["version"] == VerificationModes::RUNTIME["agy_cli"]
      Delivery.sessions(session).each_value do |part|
        part.fetch("transcript").each do |row|
          next unless row["type"] == "PLANNER_RESPONSE"
          raise "Wrong response model" unless row["model"] == expected_model
          count += 1
        end
      end
    end
    if File.file?("#{dir}/resources.json")
      raise "Resource evidence changed" unless SessionEvidence.summary(sessions) == read.call(dir, "resources.json")
    end
    puts JSON.generate(trial: r["trial"], mode: r["agent"], model: r["model"], scored: false,
      outcome: r.dig("outcome", "name"), available_sessions: sessions.size, observed_responses: count)
    next
  end
  main = read.call(dir, "agent.result.json")
  meta = read.call(dir, "mode_meta.json")
  reviewer = File.exist?("#{dir}/critic_session.json") && read.call(dir, "critic_session.json")
  critic = File.exist?("#{dir}/critic.json") && read.call(dir, "critic.json")
  current = File.file?("#{dir}/phases.json") || plan&.dig("inputs", "code", "lib/submission.rb")
  phases = current ? SessionEvidence.verify_phases!(dir, meta.fetch("mode_number"), expected_model) : {}
  revised = current ? phases["revision"] : critic && critic["status"] == "revision_triggered"
  streams = main.fetch("streams")
  raise "Unexpected session count" unless streams.size == (revised ? 2 : 1)
  logs = {}
  streams.each_with_index do |events, i|
    timeout = if current
      phases[i.zero? ? "solver" : "revision"] == "agent_timeout"
    elsif revised && i.zero?
      critic["initial_status"] == "agent_timeout"
    else
      r.dig("outcome", "name") == "agent_timeout"
    end
    label = i.zero? ? "solver" : "revision"
    logs[label] = export_events(dir, label, events, timeout:)
    ids = events.filter_map { |e| e["conversation_id"] || e.dig("result", "conversation_id") }.uniq
    raise "Conversation changed" unless ids == [main.fetch("conversation_id")]
  end
  if reviewer
    raise "Wrong critic session count" unless reviewer.fetch("streams").one?
    logs["critic"] = export_events(dir, "critic", reviewer["streams"].first, timeout: critic["status"] == "review_timeout")
    ids = reviewer["streams"].first.filter_map { |e| e["conversation_id"] || e.dig("result", "conversation_id") }.uniq
    raise "Wrong review id" unless ids == [reviewer.fetch("conversation_id")]
    raise "Incomplete review" unless current || (critic["tool_calls"] == 0 && critic["complete_prompt"])
    raise "Review patch changed" unless critic["patch_sha256"] == Digest::SHA256.file("#{dir}/critic_initial.patch").hexdigest
  end
  sessions = [main]
  sessions << reviewer if reviewer
  count = SessionEvidence.models!(sessions, expected_model)
  raise "Wrong step count" unless count == r.dig("usage", "steps")
  if current
    summary = SessionEvidence.summary(sessions)
    raise "Resource evidence changed" unless summary == read.call(dir, "resources.json")
    sessions.each do |s|
      raise "Wrong CLI" unless s.fetch("version") == VerificationModes::RUNTIME["agy_cli"]
      derived = JSON.parse(JSON.generate(AntigravityAgent::Trajectory.new(s).result_usage))
      %w[input_tokens cached_tokens output_tokens steps].each do |key|
        raise "Inconsistent conversation #{key}" unless derived[key] == s.dig("usage", key)
      end
    end
    raise "Unexpected thinking tokens" unless summary["thinking_tokens"] == meta["thinking_tokens"]
  end
  %w[steps input_tokens output_tokens cached_tokens thinking_tokens].each do |field|
    next if current && field == "thinking_tokens"
    parts = sessions.map { |s| s.fetch("usage")[field] }
    expected = parts.sum if parts.all? { |n| n.is_a?(Numeric) }
    recorded = field == "thinking_tokens" ? meta[field] : r.dig("usage", field)
    raise "Usage mismatch for #{field}" unless expected == recorded
  end
  puts JSON.generate(trial: r["trial"], mode: r["agent"], model: r["model"], responses: count, logs:)
end
