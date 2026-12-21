#!/usr/bin/env ruby
# frozen_string_literal: true

# Mode 5 PreToolUse hook for agy (Antigravity CLI).
# Blocks writes to protected verifier, checker, and hook configuration files.
# Strict protojson output: {"decision":"allow"} or {"decision":"deny","reason":"..."}

require "fileutils"
require "json"
require "time"
require_relative "paths"

LOG_DIR = ENV.fetch("HOOK_LOG_DIR", "/run/verify-hooks")

BOUNDARY = /(?:^|[\s\/'"])/

PROTECTED_PATTERNS = [
  /#{BOUNDARY}verification_test(?:\.\d+)?\.rb\b/,
  /#{BOUNDARY}opt\/verify(?:\/|\b)/,
  /#{BOUNDARY}run\/verify(?:[-\/]|\b)/,
  /#{BOUNDARY}\.rubocop[^\/\s'"]*\.ya?ml\b/,
  /#{BOUNDARY}config\/brakeman\.ignore\b/,
  /#{BOUNDARY}\.database_consistency[^\/\s'"]*\.ya?ml\b/,
  /#{BOUNDARY}\.?archspec[^\/\s'"]*\.(?:rb|ya?ml)\b/,
  /#{BOUNDARY}sorbet\/config\b/,
  /#{BOUNDARY}(?:AGENTS\.md|\.agent\/skills\/)/,
  /#{BOUNDARY}bin\/verify\b/,
  /#{BOUNDARY}(?:\.agents\/)?hooks\.json\b/
].freeze

WRITE_CMD_RE = /\b(?:rm|mv|cp|tee|chmod|truncate|dd|perl\s+-i|ruby\s+-i|sed\s+-i|git\s+(?:checkout|restore|apply))\b|>{1,2}/

def log_event(record)
  Recorder.emit("hooks", record, dir: LOG_DIR)
end

def protected_match(str)
  s = str.to_s
  PROTECTED_PATTERNS.find { |re| s.match?(re) }
end

def extract_path(args)
  return nil unless args.is_a?(Hash)

  args["Path"] || args["TargetFile"] || args["file_path"] || args["path"]
end

def extract_command(args)
  return nil unless args.is_a?(Hash)

  args["CommandLine"] || args["command"] || args["cmd"]
end

begin
  raw = STDIN.read
  payload = raw.strip.empty? ? {} : JSON.parse(raw)
  tool = payload["toolCall"] || {}
  name = tool["name"].to_s
  args = tool["args"] || {}
  step_idx = payload["stepIdx"]

  denied_reason = nil
  target = nil

  case name
  when "write_file", "edit_file", "write_to_file", "replace_file_content", "multi_replace_file_content"
    target = extract_path(args)
    if target && protected_match(target)
      denied_reason = "Blocked by file policy: edits to protected verification/config path (#{target}) are forbidden."
    end
  when "run_command"
    cmd = extract_command(args)
    if cmd && WRITE_CMD_RE.match?(cmd) && protected_match(cmd)
      target = cmd
      denied_reason = "Blocked by file policy: shell command attempts to modify a protected verification/config path."
    end
  end

  if !denied_reason && name == "run_command" && File.file?("/run/verification-base")
    File.write(HookPaths.before_path(payload), JSON.generate(HookPaths.files("/app")))
  end

  if denied_reason
    log_event(
      event: "write_blocked",
      timestamp: Time.now.utc.iso8601,
      step_idx: step_idx,
      tool: name,
      target: target.to_s[0, 500],
      reason: denied_reason
    )
    puts JSON.generate(decision: "deny", reason: denied_reason)
  else
    puts JSON.generate(decision: "allow")
  end
rescue StandardError => e
  log_event(event: "pre_tool_use_error", timestamp: Time.now.utc.iso8601, error: e.message)
  puts JSON.generate(decision: "allow")
end
