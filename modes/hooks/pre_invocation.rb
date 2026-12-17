#!/usr/bin/env ruby
# frozen_string_literal: true

# Mode 5 PreInvocation hook for agy (Antigravity CLI).
# Atomically drains pending per-file diagnostics produced by PostToolUse,
# records delivery against invocationNum, and injects them as strict protojson
# systemMessage steps.

require "fileutils"
require "json"
require "securerandom"
require "time"

LOG_DIR = ENV.fetch("HOOK_LOG_DIR", "/run/verify-hooks")
PENDING_PATH = File.join(LOG_DIR, "pending.jsonl")

def log_event(record)
  FileUtils.mkdir_p(LOG_DIR)
  File.open(File.join(LOG_DIR, "events.jsonl"), "a") { |f| f.puts(JSON.generate(record)) }
rescue StandardError
  nil
end

begin
  raw = STDIN.read
  payload = raw.strip.empty? ? {} : JSON.parse(raw)
  invocation_num = payload["invocationNum"]

  unless File.file?(PENDING_PATH)
    puts "{}"
    exit 0
  end

  drained_path = File.join(LOG_DIR, "draining-#{SecureRandom.hex(4)}.jsonl")
  begin
    File.rename(PENDING_PATH, drained_path)
  rescue Errno::ENOENT
    puts "{}"
    exit 0
  end

  items = File.readlines(drained_path, chomp: true).filter_map do |line|
    line.strip.empty? ? nil : JSON.parse(line)
  end
  File.delete(drained_path)

  if items.empty?
    puts "{}"
    exit 0
  end

  now = Time.now.utc.iso8601
  items.each do |item|
    log_event(
      event: "diagnostic_delivered",
      diag_id: item["diag_id"],
      path: item["path"],
      invocation_num: invocation_num,
      timestamp: now
    )
  end

  body = items.map do |item|
    "[Verification Hook #{item['diag_id']}] #{item['path']}:\n#{item['message']}"
  end.join("\n\n")

  puts JSON.generate(
    injectSteps: [
      { systemMessage: { systemMessage: body } }
    ]
  )
rescue StandardError => e
  log_event(event: "pre_invocation_error", timestamp: Time.now.utc.iso8601, error: e.message)
  puts "{}"
end
