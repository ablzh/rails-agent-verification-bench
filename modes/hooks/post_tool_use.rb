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

COVERED_PATH_RE = %r{(?:^|/)(?:(?:saas/)?app/(?:models|controllers|jobs|mailers|helpers|channels|views)/.*|db/migrate/.*|lib/.*|config/routes)\.rb\z}

def log_event(record)
  FileUtils.mkdir_p(LOG_DIR)
  File.open(File.join(LOG_DIR, "events.jsonl"), "a") { |f| f.puts(JSON.generate(record)) }
rescue StandardError
  nil
end

def queue_diagnostic(record)
  FileUtils.mkdir_p(LOG_DIR)
  File.open(File.join(LOG_DIR, "pending.jsonl"), "a") { |f| f.puts(JSON.generate(record)) }
end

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

def capture_snapshot(snapshot_id, chdir)
  snap_dir = File.join(LOG_DIR, "snapshots")
  FileUtils.mkdir_p(snap_dir)
  tmp_idx = File.join(snap_dir, "#{snapshot_id}.idx")
  env = { "GIT_INDEX_FILE" => tmp_idx }

  _, _, s1 = Open3.capture3(env, "git", "read-tree", "HEAD", chdir: chdir)
  return nil unless s1.success?

  _, _, s2 = Open3.capture3(env, "git", "add", "-A", chdir: chdir)
  return nil unless s2.success?

  diff_out, _, s3 = Open3.capture3(env, "git", "diff", "--binary", "--cached", "HEAD", chdir: chdir)
  return nil unless s3.success?

  path = File.join(snap_dir, "#{snapshot_id}.patch")
  File.binwrite(path, diff_out)
  path
rescue StandardError
  nil
ensure
  File.delete(tmp_idx) if tmp_idx && File.exist?(tmp_idx)
end

begin
  raw = STDIN.read
  payload = raw.strip.empty? ? {} : JSON.parse(raw)
  tool = payload["toolCall"] || {}
  args = tool["args"] || {}
  cwd = payload["cwd"].to_s.empty? ? Dir.pwd : payload["cwd"]
  path = args["Path"] || args["TargetFile"] || args["file_path"] || args["path"]

  if path.nil? || !COVERED_PATH_RE.match?(path) || !File.file?(File.expand_path(path, cwd))
    puts "{}"
    exit 0
  end

  rel_path = File.expand_path(path, cwd).delete_prefix("#{File.expand_path(cwd)}/")
  cmd = if CMD_OVERRIDE
    format(CMD_OVERRIDE, path: Shellwords.escape(rel_path))
  else
    "#{BUNDLE} rubocop --cache false --config #{VERIFY_ROOT}/checks/rubocop_behavioral.yml --format simple #{Shellwords.escape(rel_path)}"
  end

  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  output, exit_code, timed_out = run_with_timeout(cmd, chdir: cwd, timeout: CMD_TIMEOUT)
  duration = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(3)

  if timed_out
    log_event(
      event: "hook_timeout",
      timestamp: Time.now.utc.iso8601,
      step_idx: payload["stepIdx"],
      path: rel_path,
      duration_s: duration
    )
  elsif exit_code != 0 && !output.strip.empty?
    diag_id = "diag-#{Time.now.utc.strftime('%Y%m%dT%H%M%SZ')}-#{SecureRandom.hex(4)}"
    snapshot_path = capture_snapshot(diag_id, cwd)
    excerpt = output.strip[0, 3000]

    log_event(
      event: "diagnostic_generated",
      diag_id: diag_id,
      timestamp: Time.now.utc.iso8601,
      step_idx: payload["stepIdx"],
      path: rel_path,
      exit_code: exit_code,
      duration_s: duration,
      snapshot_path: snapshot_path,
      message: excerpt
    )
    queue_diagnostic(diag_id: diag_id, path: rel_path, message: excerpt)
  else
    log_event(
      event: "hook_clean",
      timestamp: Time.now.utc.iso8601,
      step_idx: payload["stepIdx"],
      path: rel_path,
      duration_s: duration
    )
  end

  puts "{}"
rescue StandardError => e
  log_event(event: "post_tool_use_error", timestamp: Time.now.utc.iso8601, error: e.message)
  puts "{}"
end
