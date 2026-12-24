# frozen_string_literal: true

require "bundler/setup"
require "open3"
require_relative "../lib/series"
require_relative "../lib/audit"
require_relative "storage_sensitivity/recheck"
require_relative "storage_sensitivity/report"

module StorageSensitivity
  ROOT = File.expand_path("..", __dir__)
  WORK = File.join(ROOT, "work")

  class Study
    # Match bin/analyze exactly. Changing the task order changes seeded resampling.
    ORDER = VerificationModes::STRATA.values.flat_map { |s| s.fetch("tasks").map { |t| t.fetch("id") } }.freeze

    def initialize(work, plan, task_order: ORDER)
      @work = File.realpath(work)
      @plan = plan
      @inputs = plan.fetch("inputs")
      @tasks = task_order
      raise "Unexpected task order or scope" unless @tasks.sort == @inputs.fetch("tasks").keys.sort
      @runs = "#{@work}/matrix-runs"
      @out = "#{@work}/storage-sensitivity-v1"
    end

    def run(execute:, preflight: nil, &verifier)
      File.open("#{@work}/schedule.json.lock") do |lock|
        raise "Schedule busy" unless lock.flock(File::LOCK_EX | File::LOCK_NB)
        rows = scan
        counts = rows.map { |row| row[:flag] }.tally
        return counts unless execute

        raise "Linked output directory" if File.symlink?(@out)
        Dir.mkdir(@out, 0o700) unless Dir.exist?(@out)
        save("selection.json", JSON.pretty_generate(rows.map { |r| r.slice(:identity, :flag) }))
        rows.each do |row|
          row[:analysis] = row.fetch(:primary)
          next unless row[:flag] == "eligible"

          id = row.fetch(:identity)
          unless File.exist?("#{@out}/#{id.fetch(:cell_id)}")
            raise "Lost reservation" if File.exist?("#{@out}/summary.json")
            preflight&.call(id.fetch(:task_id))
          end
          tests = @inputs.fetch("tests").fetch(id.fetch(:task_id))
          row[:recheck] = StorageSensitivity.recheck(@out, id.transform_keys(&:to_s), File.binread(row.fetch(:patch)), tests) do |bytes, &save|
            verifier.call(id.fetch(:task_id), bytes, &save)
          end
          row[:analysis] = StorageSensitivity.outcome(row[:primary], row[:recheck], row[:audit_grade])
        end
        report = StorageSensitivity.report(rows, @tasks)
        save("cells.csv", StorageSensitivity.ledger(rows))
        save("report.md", StorageSensitivity.markdown(report))
        save("summary.json", JSON.pretty_generate(report.merge(series: @inputs.fetch("series"),
          selection_sha256: StorageSensitivity.digest("#{@out}/selection.json"))))
        counts
      end
    end

    private

    def save(name, bytes)
      path = "#{@out}/#{name}"
      if File.exist?(path)
        raise "Changed #{name}" if File.symlink?(path) || File.binread(path) != bytes.b
      else
        StorageSensitivity.write_once(path, bytes)
      end
    end

    def scan
      # The runner's existing history reader checks every attempt and receipt.
      history = Series::History.new({ runs_dir: @runs, max_quota_retries: 3 }, @plan)
      raise "Finish the series and audit before analysis" unless history.stats[:modes].sum == @plan.fetch("total")
      rows = @plan.fetch("cells").map { |cell| inspect_cell(cell) }
      export = CSV.generate do |csv|
        csv << rows.first.fetch(:primary).keys
        rows.each { |entry| csv << entry.fetch(:primary).values }
      end
      raise "Stale primary export" unless File.binread("#{@work}/runs.csv") == export.b

      rows
    end

    def inspect_cell(cell)
      dir, result = Results.primary(@runs, cell, @plan)
      primary = Results.row(@runs, cell, @plan, [dir, result])
      patch = "#{dir}/agent.patch"
      raise "Linked submission" unless File.realpath(patch) == patch
      audit = Results.read("#{dir}/audit.json")
      identity = primary.slice(:series, :cell_id, :task_id, :trial).merge(patch_sha256: StorageSensitivity.digest(patch))
      raise "Missing or stale audit" unless %w[measured unknown].include?(audit["status"]) &&
        audit.values_at("trial", "patch_sha256") == identity.values_at(:trial, :patch_sha256)
      if primary[:stability]
        repeat = audit.fetch("repeat_grade")
        checkpoint = Results.read("#{dir}/repeat_grade.json")
        if repeat["status"] == "measured"
          raise "Stale browser checkpoint" unless checkpoint == audit.slice("trial", "patch_sha256", "repeat_grade")
        end
      end
      evidence = Results.read("#{dir}/evidence.json")
      files = %w[result.json mode_meta.json audit.json evidence.json verifier.log]
      files << "checks.json" if File.exist?("#{dir}/checks.json")
      identity[:files] = files.to_h { |name| [name, StorageSensitivity.digest("#{dir}/#{name}")] }
      flag = "other"
      if evidence["visible_exit"] == 1
        raise "Contradictory grade" if files.include?("checks.json")
        info = Audit.static(File.binread(patch))
        raise "Inconsistent changed paths" unless info[:changed_files] == audit.fetch("changed_files")
        flagged = !primary[:tampered_files].to_s.empty? || info[:protected_files].any? ||
          info[:test_weakened_flags].any? || info[:silencing_flags].any?
        flag = StorageSensitivity.classify(task: cell.fetch("task"), reward: result["reward"], evidence: evidence,
          log: File.binread("#{dir}/verifier.log"), changed: info[:changed_files], flagged: flagged)
      end
      { primary: primary, identity: identity, patch: patch, flag: flag, audit_grade: repeat }
    end
  end

  def self.main(execute:)
    manifest = Results.read("#{ROOT}/docs/protocol-v1.0.json")
    schedule = "#{WORK}/schedule.json"
    expected = manifest.fetch("private_artifact_sha256").fetch("work/schedule.json")
    raise "Different frozen schedule" unless digest(schedule) == expected
    plan = Results.read(schedule)
    config = Lemans::Config.load_file("#{WORK}/bench-ready")
    raise "Wrong or changed v1.0 inputs" unless !plan["pilot"] && plan["model"] == "gemini-helium-xhigh" &&
      plan.fetch("cells").size == 360 && plan.dig("inputs", "series") == manifest.fetch("series") &&
      Series.inputs(config, plan) == plan.fetch("inputs")
    tasks = config.tasks.to_h { |task| [task.name, task] }
    preflight = lambda do |name|
      image = tasks.fetch(name).environment_image.name
      found, status = Open3.capture2("docker", "image", "inspect", "--format", "{{.Id}}", image, err: File::NULL)
      raise "Docker unavailable or wrong image for #{name}" unless status.success? && found.strip == image
    end
    Study.new(WORK, plan).run(execute: execute, preflight: preflight) do |name, patch, &save|
      verify(tasks.fetch(name), patch, &save)
    end
  end
end

if $PROGRAM_NAME == __FILE__
  usage = "Usage: bundle exec ruby analysis/storage_sensitivity.rb --plan | --run"
  if ARGV == ["--help"] || ARGV == ["-h"]
    puts usage, "--plan   Check the audited v1.0 export without writing or starting Docker.",
         "--run    Perform the supplementary rechecks once and save the private comparison."
    exit
  end
  abort usage unless ARGV == ["--plan"] || ARGV == ["--run"]
  execute = ARGV == ["--run"]
  begin
    counts = StorageSensitivity.main(execute: execute)
    puts "Storage cursor selection #{JSON.generate(counts)}"
    puts "Private report saved under work/storage-sensitivity-v1/" if execute
  rescue StandardError => e
    abort "Storage sensitivity analysis stopped: #{e.message.lines.first.to_s.strip[0, 180]}"
  end
end
