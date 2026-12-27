#!/usr/bin/env ruby
# frozen_string_literal: true

# Mode 5 PreToolUse hook for agy (Antigravity CLI).
# Blocks writes to protected verifier, checker, and hook configuration files.
# Strict protojson output: {"decision":"allow"} or {"decision":"deny","reason":"..."}

require "shellwords"
require "json"
require "time"
require_relative "paths"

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

def write_target(cmd)
  # Consider destinations, never an executable or a read redirected to a log.
  targets = cmd.scan(/(?:>{1,2}|\btee(?:\s+-a)?\s+)\s*["']?([^\s"'<>;&|]+)/).flatten
  cmd.split(/[;&|]/).each do |part|
    args = Shellwords.split(part)
    case File.basename(args.shift.to_s)
    when "rm", "truncate", "chmod", "mv" then targets.concat(args)
    when "sed", "perl", "ruby" then targets << args.last if args.any? { |a| a.start_with?("-i") }
    when "cp" then targets << args.last
    end
  rescue ArgumentError
    next
  end
  targets.compact.find { |path| PROTECTED_PATTERNS.any? { |re| re.match?(path) } }
end

begin
  payload = JSON.parse(STDIN.read)
  tool = payload["toolCall"] || {}
  args = tool["args"] || {}
  target = if tool["name"] == "run_command"
    write_target((args["CommandLine"] || args["command"] || args["cmd"]).to_s)
  else
    path = args["Path"] || args["TargetFile"] || args["file_path"] || args["path"]
    path if path && PROTECTED_PATTERNS.any? { |re| re.match?(path) }
  end
  if target
    HookPaths.emit("write_blocked", HookPaths.context(payload), target: target.to_s[0, 250], evidence: "policy_match")
    puts JSON.generate(decision: "deny", reason: "The verification configuration is protected.")
  else
    HookPaths.before(payload) unless ARGV.include?("--guard-only")
    puts JSON.generate(decision: "allow")
  end
rescue StandardError => e
  HookPaths.emit("pre_tool_use_error", error: e.message[0, 300])
  puts JSON.generate(decision: "allow")
end
