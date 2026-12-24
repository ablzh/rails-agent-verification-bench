# frozen_string_literal: true

require_relative "failure"
require_relative "../../lib/replay"
require "time"

module StorageSensitivity
  ARTIFACTS = %w[verifier.log evidence.json checks.json].freeze

  def self.verify(task, contents)
    Replay.with_submission(task, contents) do |environment, patch|
      grade = Lemans::Trial::Verifier.new(task, environment, patch).verify! do |file, name|
        yield name, file.read if ARTIFACTS.include?(name)
      end
      grade.reward
    end
  end

  def self.write_once(path, bytes)
    File.open(path, "wx", 0o600) do |file|
      file.write(bytes)
      file.fsync
    end
  end

  def self.digest(path)
    raise "Linked file: #{path}" if File.symlink?(path)

    Digest::SHA256.file(path).hexdigest
  end

  def self.artifacts(dir)
    ARTIFACTS.select { |name| File.exist?("#{dir}/#{name}") }.to_h { |name| [name, digest("#{dir}/#{name}")] }
  end

  # Reserve before Docker starts. An interrupted measurement is spent even if
  # the grader never returned. An exclusive schedule lock covers the whole batch.
  def self.recheck(root, identity, patch, tests, &verifier)
    raise "Changed patch" unless identity.fetch("patch_sha256") == Digest::SHA256.hexdigest(patch)
    dir = File.join(root, identity.fetch("cell_id"))
    reservation = "#{dir}/reservation.json"
    receipt = "#{dir}/receipt.json"
    if File.exist?(dir)
      raise "Stale reservation" if File.symlink?(dir) || JSON.parse(File.read(reservation))["identity"] != identity
      return { "status" => "interrupted" } unless File.file?(receipt)
    else
      Dir.mkdir(dir, 0o700)
      write_once(reservation, JSON.generate(identity: identity, started_at: Time.now.utc.iso8601))
      result = begin
        reward = verifier.call(patch) { |name, bytes| write_once("#{dir}/#{name}", bytes) if ARTIFACTS.include?(name) }
        { reward: reward }
      rescue StandardError => e
        { error_class: e.class.name }
      end
      write_once(receipt, JSON.generate(result.merge(reservation: digest(reservation), files: artifacts(dir),
                                                    finished_at: Time.now.utc.iso8601)))
    end

    saved = JSON.parse(File.read(receipt))
    raise "Changed recheck evidence" unless saved.fetch("reservation") == digest(reservation) &&
      saved.fetch("files") == artifacts(dir)
    return { "status" => "technical_error" } if saved.key?("error_class")

    measurement(dir, saved.fetch("reward"), tests)
  end

  def self.measurement(dir, reward, tests)
    log = File.binread("#{dir}/verifier.log")
    return { "status" => "technical_error" } if log.strip.empty?

    evidence = JSON.parse(File.read("#{dir}/evidence.json"))
    if evidence == { "visible_exit" => 1 } && reward == 0 && !File.exist?("#{dir}/checks.json")
      return { "status" => "recurrence" } if signature?(log)

      return { "status" => "measured", "visible_exit" => 1, "checks" => nil, "reward" => 0.0 }
    end
    report = JSON.parse(File.read("#{dir}/checks.json"))
    checks = report.fetch("checks")
    raise "Invalid evidence" unless evidence["visible_exit"] == 0 && [0, 1].include?(evidence["hidden_exit"]) &&
      !evidence["error"] && checks.keys.sort == tests && evidence["checks"] == tests.size &&
      (checks.values - ["pass", "fail", "fail (allowed)", "error", "skip"]).empty?
    expected = 0.0
    if evidence["hidden_exit"].zero? && Array(report["failures"]).empty?
      grading = report.fetch("grading")
      expected = Lemans::Trial::Verifier.reward_from(1.0, checks, base_reward: grading["base_reward"],
                                                     points: grading.fetch("points", {}))
    end
    raise "Inconsistent reward" unless reward == expected

    { "status" => "measured", "visible_exit" => 0, "checks" => checks, "reward" => reward }
  rescue KeyError, TypeError, JSON::ParserError, Errno::ENOENT, RuntimeError
    { "status" => "technical_error" }
  end
end
