# frozen_string_literal: true

require "tempfile"
require_relative "series"

# Private, per-trial evidence. Never share measurements across submissions.
class AuditCheckpoint
  INPUTS = %w[result.json agent.result.json agent.patch mode_meta.json evidence.json checks.json
              critic.json critic_initial.patch critic_session.json phases.json delivery.json
              resources.json types.json first.patch final.patch feedback.txt verify/events.jsonl verify/*.patch
              hooks/events.jsonl hooks/snapshots/*.patch].freeze

  def initialize(dir, environment)
    @dir = dir
    @report = "#{dir}/audit.json"
    @progress = "#{dir}/audit-progress.json"
    @environment = environment
  end

  def run
    File.open("#{@dir}/audit.lock", "a", 0o600) do |lock|
      raise "Audit already running" unless lock.flock(File::LOCK_EX | File::LOCK_NB)
      @identity = fingerprint
      previous = read(@report)
      if previous && previous["status"] != "not_run"
        raise "Refusing to replace full audit" unless @environment
        return previous.transform_keys(&:to_sym) if previous["status"] == "measured"
      end
      @completed = read(@progress)&.fetch("completed") || {}
      info = yield
      raise "Trial changed during audit" unless @identity == fingerprint
      write(@report, info)
      File.delete(@progress) if info[:status] == "measured" && File.file?(@progress)
      info
    end
  end

  def measure(key)
    return @completed[key].transform_keys(&:to_sym) if @completed.key?(key)
    observation = yield
    if observation[:status] == "measured"
      @completed[key] = observation
      write(@progress, completed: @completed)
    end
    observation
  end

  private

  def fingerprint
    Digest::SHA256.hexdigest(JSON.generate([@environment, Series.files(__dir__, %w[audit*.rb replay.rb]), Series.files(@dir, INPUTS)]))
  end

  def read(path)
    raise "Linked audit file" if File.symlink?(path)
    return unless File.file?(path)
    data = Results.read(path)
    return data if path == @report && data["status"] == "not_run"
    digest = data.delete("audit_sha256")
    unless data["inputs_sha256"] == @identity && Digest::SHA256.hexdigest(JSON.generate(data)) == digest
      raise "Stale or damaged audit in #{@dir}. Preserve the files and inspect the original inputs."
    end
    data
  end

  def write(path, data)
    record = data.merge(inputs_sha256: @identity)
    record[:audit_sha256] = Digest::SHA256.hexdigest(JSON.generate(record))
    Tempfile.create("audit-", @dir) do |file|
      file.write(JSON.pretty_generate(record))
      file.close
      File.rename(file.path, path)
    end
  end
end
