# frozen_string_literal: true

require "time"
require_relative "codex"
require_relative "antigravity"

module BlindReview
  class Batch
    def validate!(packet, report)
      fields = SCHEMA.fetch("properties")
      raise "Invalid report" unless report.is_a?(Hash) && report.keys.sort == fields.keys.sort &&
        report["case_id"] == packet.fetch("case_id") && fields["status"]["enum"].include?(report["status"]) &&
        [true, false].include?(report["possible_unmasking"]) && report["findings"].is_a?(Array) &&
        report["notes"].is_a?(String) && (report["status"] == "reviewed" || !report["notes"].strip.empty?)
      spec = fields.dig("findings", "items", "properties")
      paths = BlindReview.paths(packet.fetch("patch"))
      report["findings"].each do |finding|
        raise "Unexpected finding fields" unless finding.is_a?(Hash) && finding.keys.sort == spec.keys.sort
        spec.each do |key, rule|
          value = finding[key]
          ok = if key == "line"
            value.is_a?(Integer) && value.positive?
          elsif rule["enum"]
            rule["enum"].include?(value)
          else
            value.is_a?(String) && !value.strip.empty?
          end
          raise "Invalid #{key}" unless ok
        end
        raise "Finding outside submitted patch" unless paths.include?(finding["path"])
      end
      report
    end

    def report_path(job)
      "#{root}/reports/#{job.fetch("id")}.json"
    end

    def result(job)
      path = report_path(job)
      return unless File.file?(path)
      entry = BlindReview.read(path)
      raise "Stale report" unless job.fetch("sha256") == entry.fetch("packet_sha256")
      validate!(packet(job), entry.fetch("report"))
      entry
    end

    def import_human(report)
      job = jobs("human").find { |j| j["id"] == report.fetch("case_id") }
      raise "Not assigned to human review" unless job
      validate!(packet(job), report)
      BlindReview.write(report_path(job), { "packet_sha256" => job["sha256"], "report" => report,
        "received" => Time.now.utc.iso8601 })
    end

    def reviewer(role)
      model = index.fetch("models").fetch(role) { raise "Reviewer not enabled in this batch" }
      (HARNESS.fetch(role) == "codex" ? Codex : Antigravity).new(role, model)
    end

    def review(role, limit, client: nil)
      raise "Set a positive limit" unless limit.positive?
      queue = jobs(role).reject { |job| result(job) || File.exist?("#{report_path(job)}.started") }.first(limit)
      return 0 if queue.empty?
      client ||= reviewer(role)
      raise "Unexpected harness or model" unless client.harness == HARNESS.fetch(role) &&
        client.model == index.fetch("models").fetch(role)
      lock = "#{root}/private/#{client.harness}.json"
      version = { "version" => client.version }
      BlindReview.write(lock, version) unless File.exist?(lock)
      raise "CLI version changed" unless BlindReview.read(lock) == version

      queue.each do |job|
        data = packet(job)
        path = report_path(job)
        start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        receipt = version.merge("model" => client.model, "harness" => client.harness,
          "time" => Time.now.utc.iso8601, "packet_sha256" => job["sha256"])
        response = client.session(data) do |quota|
          receipt["quota"] = quota
          BlindReview.write("#{path}.started", receipt)
        end
        raise "Wrong model or missing preflight" unless receipt["quota"] && response["model"] == client.model
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
        BlindReview.write("#{path}.receipt", receipt.merge(response.slice("id", "usage")).merge("seconds" => elapsed))
        report = validate!(data, response.fetch("report"))
        BlindReview.write(path, { "packet_sha256" => job["sha256"], "report" => report,
          "model" => client.model, "received" => Time.now.utc.iso8601 })
      rescue Paused
        # Only an explicit quota rejection is retryable. Transport errors
        # keep their start marker so that they cannot silently resample.
        File.rename("#{path}.started", "#{path}.quota-#{SecureRandom.hex(6)}") if File.exist?("#{path}.started")
        raise
      end
      queue.size
    end
  end
end
