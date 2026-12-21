# frozen_string_literal: true

require "json"
require "digest"
require "open3"
require "shellwords"

module Findings
  module_function

  def entry(rule, path, line, message, evidence = nil)
    { "rule" => rule, "path" => path.to_s.delete_prefix("/app/"), "line" => line,
      "message" => message, "evidence" => evidence }.compact
  end

  # Match a multiset. A second violation of an existing rule in a file must survive.
  def subtract(current, baseline)
    prior = baseline.group_by { |f| key(f) }
    current.reject { |f| prior[key(f)]&.pop }
  end

  def key(f)
    f.values_at("rule", "path", "message", "evidence")
  end

  def parse(name, text)
    case name
    when "rubocop_rails"
      JSON.parse(text).fetch("files").flat_map do |file|
        path = file.fetch("path")
        lines = File.readlines(path, chomp: true) if file["offenses"].any? && File.file?(path) && !File.symlink?(path)
        file.fetch("offenses").map do |item|
          number = item.dig("location", "start_line")
          source = lines && number && lines[number - 1]
          entry(item.fetch("cop_name"), path, number, item.fetch("message"), source && Digest::SHA256.hexdigest(source.strip))
        end
      end
    when "archspec"
      JSON.parse(text).fetch("violations").map { |x| entry(x.fetch("rule"), x.fetch("path"), x["line"], x["message"], x["evidence"]) }
    when "brakeman"
      data = JSON.parse(text)
      raise "Brakeman scan incomplete" unless data.fetch("errors", []).empty?
      data.fetch("warnings").map { |w| entry(w["warning_type"], w["file"], w["line"], w["message"], w["fingerprint"]) }
    when "database_consistency"
      text.lines.filter_map do |line|
        next if line.strip.empty? || line.start_with?("Loaded configurations:")
        parts = line.strip.match(/\A(\S+)\s+fail\s+(\S+)\s+(.+)\z/)
        raise "database_consistency: #{line[0, 240]}" unless parts
        entry(parts[1], parts[2], nil, parts[3])
      end
    when "sorbet"
      text.scan(/^(.+?):(\d+): (.+?) https:\/\/srb.help\/(\d+)/).map { |path, line, msg, code| entry(code, path, line.to_i, msg) }
    else
      []
    end
  end

  def command(name, root, file)
    case name
    when "rubocop_rails"
      "rubocop --cache false --config #{root}/checks/rubocop_behavioral.yml --format json #{Shellwords.escape(file) if file}"
    when "archspec" then "archspec check --format json --config #{root}/checks/archspec.rb"
    when "brakeman" then "brakeman --quiet --no-pager --exit-on-warn --exit-on-error -f json"
    when "database_consistency" then "database_consistency -c #{root}/checks/database_consistency.yml"
    when "sorbet" then "srb tc"
    when "tapioca_dsl" then "tapioca dsl --environment test --workers 2"
    else raise "Unknown checker: #{name}"
    end
  end

  def run(name, file: nil, root: ENV.fetch("VERIFY_ROOT", "/opt/verify"), override: nil)
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    cmd = override || "RAILS_ENV=test BUNDLE_GEMFILE=#{root}/Gemfile bundle exec #{command(name, root, file)}"
    # A tool failure (including malformed JSON) cannot become a successful scan.
    text, err, status = Open3.capture3(cmd)
    text = text + err if name == "sorbet"
    errors = nil
    begin
      found = if override
        status.success? ? [] : [entry(name, file, nil, text.strip)]
      else
        parse(name, text)
      end
      if !status.success? && (found.empty? || ![1, 3, 100].include?(status.exitstatus))
        raise "checker terminated: #{(err + text)[0, 650]}"
      end
      path = "#{root}/baseline.json"
      baseline = File.file?(path) ? JSON.parse(File.read(path)).fetch(name, []) : []
      fresh = subtract(found, baseline)
    rescue StandardError => e
      errors = "#{e.message} #{err[0, 350]}".strip
      fresh = []
    end
    # Raw Sorbet output contains the old diagnostics too. When any were
    # removed, render only the surviving, structured messages.
    show_output = override || name == "tapioca_dsl" || (name == "sorbet" && found&.size == fresh.size)
    duration = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start).round(3)
    { "checker" => name, "ok" => errors.nil? && fresh.empty?, "exit_code" => status.exitstatus,
      "duration_s" => duration, "error" => errors, "findings" => fresh,
      "output" => (text[0, 4000] if show_output) }.compact
  end

  def describe(result)
    return result["error"] if result["error"]
    return result["output"] if result["output"]
    result["findings"].map { |f| "#{f["path"]}:#{f["line"]} #{f["rule"]}: #{f["message"]}" }.join("\n")
  end
end
