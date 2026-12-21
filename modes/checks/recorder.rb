# frozen_string_literal: true

require "base64"
require "digest"
require "fileutils"
require "json"
require "open3"
require "socket"
require "tmpdir"

# The solver can submit events but cannot read, replace or delete the stored history.
module Recorder
  SOCKET = "/run/record-verification.sock"
  DIRS = { "verify" => "/run/verify-snapshots", "hooks" => "/run/verify-hooks" }.freeze
  module_function

  def snapshot(cwd = Dir.pwd)
    Dir.mktmpdir do |dir|
      anchor = "/run/verification-base"
      base = File.file?(anchor) ? File.read(anchor).strip : "HEAD"
      vars = { "GIT_INDEX_FILE" => "#{dir}/index" }
      excluded = %w[sorbet/ AGENTS.md saas/AGENTS.md bin/verify .agent/skills/ .agents/hooks.json]
      paths = [".", *excluded.map { |p| ":(exclude)#{p}" }]
      commands = [["read-tree", base], ["add", "-A", "--", *paths],
                  ["diff", "--binary", "--cached", base, "--", *paths]]
      commands.map do |args|
        out, err, st = Open3.capture3(vars, "git", *args, chdir: cwd)
        raise "Cannot record patch: #{err[0, 200]}" unless st.success?
        out
      end.last
    end
  end

  def emit(kind, record, dir:, patch: nil, id: nil)
    raise "Invalid snapshot id" if id && !id.match?(/\A[a-zA-Z0-9_-]+\z/)
    if patch
      path = kind == "hooks" ? "snapshots/#{id}.patch" : "#{id}.patch"
      record = record.merge(snapshot_path: File.join(dir, path), patch_sha256: Digest::SHA256.hexdigest(patch))
    end
    if File.socket?(SOCKET)
      UNIXSocket.open(SOCKET) do |s|
        s.puts JSON.generate([kind, record, id, patch && Base64.strict_encode64(patch)])
        raise "Evidence write failed" unless s.gets == "ok\n"
      end
    else
      raise "Missing recorder" if File.file?("/run/verification-base")
      store(dir, kind, record, id, patch)
    end
  end

  def store(dir, kind, record, id, patch)
    FileUtils.mkdir_p(dir)
    if patch
      raise "Invalid snapshot id" unless id&.match?(/\A[a-zA-Z0-9_-]+\z/)
      path = kind == "hooks" ? "snapshots/#{id}.patch" : "#{id}.patch"
      FileUtils.mkdir_p(File.dirname(File.join(dir, path)))
      File.open(File.join(dir, path), "wx") { |f| f.binmode; f.write(patch) }
    end
    File.open(File.join(dir, "events.jsonl"), "a") { |f| f.puts JSON.generate(record) }
  end

  def serve
    server = UNIXServer.new(SOCKET)
    File.chmod(0o622, SOCKET)
    loop do
      client = server.accept
      begin
        kind, record, id, patch = JSON.parse(client.gets(64 * 1024 * 1024))
        store(DIRS.fetch(kind), kind, record, id, patch && Base64.strict_decode64(patch))
        client.puts "ok"
      rescue StandardError => e
        warn e.class.name
      ensure
        client.close
      end
    end
  end
end

Recorder.serve if $PROGRAM_NAME == __FILE__
