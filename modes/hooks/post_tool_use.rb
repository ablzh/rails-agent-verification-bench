#!/usr/bin/env ruby
# frozen_string_literal: true

# Mode 5 PostToolUse hook for agy (Antigravity CLI).
# Runs fast per-file behavioral checks on edited Rails application files under a
# hard hang guard, captures a pre-fix git diff snapshot on findings, logs a
# stable diagnostic ID, and queues the diagnostic for PreInvocation delivery.

require "fileutils"
require "json"
require "open3"
require "securerandom"
require "shellwords"
require "time"

LOG_DIR = ENV.fetch("HOOK_LOG_DIR", "/run/verify-hooks")
VERIFY_ROOT = ENV.fetch("VERIFY_ROOT", "/opt/verify")
BUNDLE = ENV.fetch("VERIFY_BUNDLE_PREFIX", "BUNDLE_GEMFILE=#{VERIFY_ROOT}/Gemfile bundle exec")
CMD_TIMEOUT = Integer(ENV.fetch("HOOK_CMD_TIMEOUT", "50"))
CMD_OVERRIDE = ENV["HOOK_CHECK_CMD_OVERRIDE"] # optional shell template with %{path} for host smoke tests

require_relative "paths"
require_relative "../checks/findings"
require_relative "../checks/feedback"

def run_with_timeout(cmd, chdir:, timeout:)
  out_r, out_w = IO.pipe
  pid = Process.spawn(cmd, chdir: chdir, out: out_w, err: out_w, pgroup: true)
  out_w.close

  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
  timed_out = false
  status = nil
  chunks = +""

  loop do
    if IO.select([out_r], nil, nil, 0.05)
      begin
        chunks << out_r.read_nonblock(8192)
      rescue IO::WaitReadable, EOFError
        nil
      end
    end

    _, status = Process.waitpid2(pid, Process::WNOHANG)
    break if status

    if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      timed_out = true
      begin
        Process.kill("KILL", -pid)
      rescue Errno::ESRCH
        nil
      end
      _, status = Process.waitpid2(pid)
      break
    end
  end

  chunks << out_r.read
  [chunks, status&.exitstatus || 124, timed_out]
ensure
  out_r&.close unless out_r&.closed?
end

def log_event(record)
  Recorder.emit("hooks", record, dir: LOG_DIR)
end

begin
  payload = JSON.parse(STDIN.read)
  tool = payload.fetch("toolCall", {})
  args = tool.fetch("args", {})
  root = File.file?("/run/verification-base") ? "/app" : File.expand_path(payload["cwd"] || Dir.pwd)
  paths = if tool["name"] == "run_command"
    file = HookPaths.before_path(payload)
    before = JSON.parse(File.read(file))
    File.delete(file)
    HookPaths.files(root).reject { |path, sha| before[path] == sha }.keys
  else
    raw = args["Path"] || args["TargetFile"] || args["file_path"] || args["path"]
    raw ? [File.expand_path(raw, root).delete_prefix("#{root}/")].grep(HookPaths::COVERED) : []
  end
  paths.select! { |p| File.file?(File.join(root, p)) && !File.symlink?(File.join(root, p)) }
  unless paths.empty?
    command = if CMD_OVERRIDE && !File.file?("/run/verification-base")
      format(CMD_OVERRIDE, path: Shellwords.escape(paths.first))
    else
      "#{BUNDLE} rubocop --cache false --config #{VERIFY_ROOT}/checks/rubocop_behavioral.yml --format json #{paths.shelljoin}"
    end
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    out, code, timed_out = run_with_timeout(command, chdir: root, timeout: CMD_TIMEOUT)
    fields = { timestamp: Time.now.utc.iso8601, step_idx: payload["stepIdx"], paths: paths, exit_code: code,
               duration_s: (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start).round(3) }
    if timed_out
      log_event(fields.merge(event: "hook_timeout"))
    elsif code == 0
      log_event(fields.merge(event: "hook_clean"))
    else
      raise "Rubocop exit #{code}" unless code == 1
      findings = if CMD_OVERRIDE && !File.file?("/run/verification-base")
        [Findings.entry(out.split(":").first, paths.first, nil, out.strip)]
      else
        baseline = JSON.parse(File.read("#{VERIFY_ROOT}/baseline.json")).fetch("rubocop_rails")
        # The CLI may launch the hook outside /app. RuboCop emits paths
        # relative to its own cwd, and source fingerprints use those paths.
        current = Dir.chdir(root) { Findings.parse("rubocop_rails", out) }
        raise "Missing lint source fingerprint" if current.any? { |f| !f["evidence"] }
        Findings.subtract(current, baseline)
      end
      log_event(fields.merge(event: "hook_clean")) if findings.empty?
      unless findings.empty?
        id = "diag-#{SecureRandom.hex(10)}"
        report = { "snapshot_id" => id, "phase" => "hook",
                   "checkers" => [{ "checker" => "rubocop_rails", "findings" => findings, "ok" => false }] }
        message = Feedback.pages(report).join("\n")
        item = { diag_id: id, path: findings.first["path"], message: message }
        record = fields.merge(item).merge(report).merge(event: "diagnostic_generated", findings: findings)
        Recorder.emit("hooks", record, dir: LOG_DIR, id: id, patch: Recorder.snapshot(root))
        FileUtils.mkdir_p(HookPaths::QUEUE)
        File.open(File.join(HookPaths::QUEUE, "pending.jsonl"), "a") { |f| f.puts JSON.generate(item) }
      end
    end
  end
  puts "{}"
rescue StandardError => e
  log_event(event: "post_tool_use_error", timestamp: Time.now.utc.iso8601, error: e.message[0, 300])
  puts "{}"
end
