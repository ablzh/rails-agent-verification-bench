# frozen_string_literal: true

require_relative "paths"
require_relative "../checks/findings"
require_relative "../checks/feedback"
require "tempfile"

module HookChecks
  include HookPaths
  extend HookPaths
  module_function

  # The checker and its subprocesses share a process group. A slow checker
  # cannot outlive its recorded timeout. No streaming truncation or pipe limit.
  def bounded(checker, paths, deadline, scope)
    started = clock
    remaining = deadline - started
    result = { "checker" => checker, "ok" => false, "findings" => [], "error" => "timeout" }
    return result.merge("skipped" => "hook_deadline") unless remaining.positive?
    Tempfile.create("hook") do |temp|
      reader, writer = IO.pipe
      pid = fork do
        Process.setpgrp
        reader.close
        begin
          override = ENV["HOOK_CHECK_CMD_OVERRIDE"] unless LIVE
          override = format(override, path: paths.first.to_s.shellescape) if override
          report = Findings.run(checker, override:, file: scope)
          report["scope"] = scope || "project"
          temp.write(JSON.generate(report))
          temp.flush
          writer.write("1")
        ensure
          exit! 0
        end
      end
      writer.close
      if IO.select([reader], nil, nil, remaining)
        if reader.read == "1"
          temp.rewind
          result = JSON.parse(temp.read)
        else
          result["error"] = "checker exited without a report"
        end
      else
        Process.kill("KILL", -pid) rescue nil
      end
      Process.wait(pid)
      reader.close
    end
    result.merge("duration_s" => (clock - started).round(3))
  end

  def run(payload, reconcile: false, closing: false)
    started = clock
    started_at = Time.now.utc.iso8601(6)
    deadline = started + (LIVE ? 48 : Integer(ENV.fetch("HOOK_CMD_TIMEOUT", "48")))
    base = root(payload)
    return unless File.directory?("#{base}/.git")
    Dir.chdir(base) do
      ctx = context(payload)
      now = files(base)
      state = DatabaseState.read
      paths, owner, selected, postponed, conflict = locked do
        path = before_path(payload)
        prior = JSON.parse(File.read("#{QUEUE}/last")) if File.file?("#{QUEUE}/last")
        prepared = JSON.parse(File.read(path)) if !reconcile && File.file?(path)
        before = prepared&.fetch("tree")
        File.delete(path) if before
        next if reconcile && !prior
        prev = prior || before || now
        delta = changed(prev, now)
        attributed = before && changed(before, now)
        # Another outstanding tool can contribute to this exact delta. A
        # shared workspace cannot prove which shell command wrote each byte.
        conflict = before && !delta.empty? && Dir["#{QUEUE}/before-*.json"].any? do |other|
          pending = JSON.parse(File.read(other))
          pending["author"] != ctx["author"] && delta.any? { |p| pending["tree"][p] != now[p] }
        end
        author = ctx["author"] if !conflict && attributed && (delta - attributed).empty?
        if !reconcile && !before && !prior
          args = payload.dig("toolCall", "args") || {}
          edited = args["Path"] || args["TargetFile"]
          delta = [File.expand_path(edited, base).delete_prefix("#{base}/")] if edited
          author = ctx["author"] if edited
        end
        tools = select_tools(delta)
        deferred = "#{QUEUE}/defer"
        old = JSON.parse(File.read(deferred)) if File.file?(deferred)
        if old && state["ready"]
          tools |= ["database_consistency"]
          author ||= old["author"] if delta.empty? && old["tree"] == key(now)
        end
        next if delta.empty? && tools.empty?
        if !state["ready"] && tools.delete("database_consistency")
          write(deferred, "author" => author, "tree" => key(now))
          waiting = true
        elsif tools.include?("database_consistency")
          File.delete(deferred) if old
        end
        write("#{QUEUE}/last", now)
        [delta, author, tools, waiting, conflict]
      end
      return unless paths
      id = "diag-#{SecureRandom.hex(10)}"
      version = key(now, state)
      scope = lint_scope(paths, now) if selected.include?("rubocop_rails")
      versions = input_versions(now, state, selected, scope)
      fields = ctx.merge("author" => owner, "paths" => paths, "version" => version, "database" => state,
        "concurrent_edits" => !!conflict, "diag_id" => id, "snapshot_id" => id, "phase" => "hook", "reconciled" => reconcile,
        "selected" => selected, "deferred" => postponed ? ["database_consistency"] : [],
        "input_versions" => versions, "started_at" => started_at)
      if closing
        emit("hook_missed", fields, reason: "handoff")
        return
      end
      emit("hook_planned", fields)
      return if selected.empty?
      patch = Recorder.snapshot(base)
      rows = selected.map do |name|
        emit("hook_started", ctx, diag_id: id, checker: name, version:, input_version: versions[name]) if clock < deadline
        bounded(name, paths, deadline, name == "rubocop_rails" ? scope : nil)
      end
      after = files(base)
      database = DatabaseState.read
      current = input_versions(after, database, selected, scope)
      same_tree = key(after, database) == version
      unchanged = same_tree && patch == Recorder.snapshot(base)
      # A different patch on an apparently identical tree is ambiguous.
      current.transform_values! { nil } if same_tree && !unchanged
      rows.each do |row|
        name = row.fetch("checker")
        row["observed"] = current[name]
        row["inputs_unchanged"] = current[name] == versions[name]
      end
      event = if rows.any? { |r| r["error"] == "timeout" }
        "hook_timeout"
      elsif rows.any? { |r| r["error"] }
        "hook_error"
      elsif rows.any? { |r| r["findings"].any? }
        "diagnostic_generated"
      else
        "hook_clean"
      end
      report = fields.merge("event" => event, "unchanged_during_check" => unchanged, "checkers" => rows,
        "timestamp" => Time.now.utc.iso8601(6), "duration_s" => (clock - started).round(3))
      Recorder.emit("hooks", report, dir: DIR, id:, patch:)
      warnings = rows.filter_map { |r| r["checker"] if r["findings"].any? }
      return if warnings.empty?
      item = fields.slice("diag_id", "root", "author", "version", "call").merge(
        "input_versions" => versions.slice(*warnings), "scope" => scope,
        "report" => report.slice("snapshot_id", "checkers", "input_versions"))
      reason = conflict ? "concurrent_edits" : "unknown_author" if !owner || owner.empty?
      dispatch(item, current, skip: reason)
    end
  end
end
