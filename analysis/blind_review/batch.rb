# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "securerandom"
require "tmpdir"
require "yaml"

module BlindReview
  ROOT = File.expand_path("../..", __dir__)
  MODES = %w[mode1-baseline mode2-skills mode3-sorbet mode4-batch mode5-hooks mode6-critic].freeze
  TASKS = YAML.safe_load_file("#{ROOT}/modes/strata.yml").fetch("strata").values.flat_map do |stratum|
    stratum.fetch("tasks").map { |task| task.fetch("id") }
  end.freeze
  ROLES = %w[primary repeat gemini claude human].freeze
  HARNESS = { "primary" => "codex", "repeat" => "codex", "gemini" => "agy", "claude" => "agy" }.freeze
  SEED = 295
  MAX_INPUT_BYTES = 512_000
  SCHEMA = JSON.parse(File.read("#{__dir__}/report.schema.json"))
  RUBRIC = File.read("#{__dir__}/rubric.md")
  # Deliberately conservative. Quarantine rather than edit the submitted code.
  MARKERS = %r{
    \bmode[\s_-]?[1-6]\b | gemini-helium | rails-foundation-canary | /Users/[^/]+/ |
    -----BEGIN[^\n]*PRIVATE\ KEY----- | (?:sk-|ghp_)[a-z0-9_-]{24,} |
    \b(?:AGENTS\.md|verification_test\.rb|solution\.patch|bin/verify|agent\.result\.json|critic_initial\.patch)\b |
    (?:^|/)(?:\.env(?:\.|$)|\.agents?/|\.git/|credentials(?:\.|/)|master\.key)
  }ix

  def self.read(path)
    raise "Unexpected link: #{path}" if File.symlink?(path)
    JSON.parse(File.read(path))
  end

  def self.write(path, data)
    File.open(path, "wx", 0o600) { |file| file.write(JSON.generate(data)) }
  end

  def self.digest(path)
    Digest::SHA256.file(path).hexdigest
  end

  def self.protocol
    files = Dir["#{__dir__}/*.rb", "#{__dir__}/rubric.md", "#{__dir__}/report.schema.json", "#{__dir__}/../blind_review.rb"].sort
    Digest::SHA256.hexdigest(JSON.generate(files.to_h { |file| [File.basename(file), digest(file)] }))
  end

  def self.paths(diff)
    diff.lines.grep(/^diff --git /).flat_map do |line|
      match = line.chomp.match(%r{\Adiff --git a/(.+?) b/(.+)\z})
      return [] unless match && match.captures.all? { |s| s.match?(%r{\A[\w./@+ -]+\z}) && (s.split("/") & ["..", ".", ""]).empty? }
      match.captures
    end.uniq.sort
  end

  # Selection depends only on the fixed design. Each task contributes
  # one cell per repetition to the shared control set. IDs use separate randomness.
  def self.assignment(plan, scope, roles = %w[primary repeat human])
    pilot = scope == "pilot"
    raise "Scope mismatch" unless %w[main pilot].include?(scope) &&
      (pilot ? TASKS.include?(plan["pilot"]) : !plan.key?("pilot"))
    tasks = pilot ? [plan.fetch("pilot")] : TASKS
    reps = pilot ? 1 : 3
    cells = plan.fetch("cells")
    expected = tasks.product(MODES, (1..reps).to_a)
    raise "Incomplete or duplicate schedule" unless plan["seed"] == SEED && plan["reps"] == reps &&
      plan["total"] == expected.size && cells.map { |c| c.values_at("task", "mode", "rep") }.sort == expected.sort
    selected = {}
    cells.each do |cell|
      task, mode, rep = cell.values_at("task", "mode", "rep")
      id = "r#{rep}__#{task}__#{mode}"
      raise "Wrong cell identity" unless cell["cell_id"] == id && cell["mode_num"] == MODES.index(mode) + 1
      selected[id] = pilot ? roles : ["primary"]
    end
    return selected if pilot

    rng = Random.new(SEED)
    tasks = tasks.sort.shuffle(random: rng)
    modes = MODES.shuffle(random: rng)
    repeats = [1, 2, 3].shuffle(random: rng)
    60.times do |i|
      task_index = i % 20
      rep = repeats[(i + task_index / 6) % 3]
      id = "r#{rep}__#{tasks[task_index]}__#{modes[i % 6]}"
      selected.fetch(id).concat(roles - %w[primary human])
      selected.fetch(id).push("human") if i < 24
    end
    selected
  end

  class Batch
    attr_reader :root, :index, :roles

    def initialize(root)
      @root = root
      @index = BlindReview.read("#{root}/private/index.json")
      raise "Review code or rubric changed" unless index.fetch("protocol") == BlindReview.protocol
      @roles = index.fetch("models").keys + ["human"]
      roles.each do |role|
        jobs(role).each { |job| raise "Invalid alias" unless job.fetch("id").match?(/\A[a-f0-9]{32}\z/) }
      end
    end

    def self.prepare(root, source, scope, primary, gemini: nil, claude: nil)
      raise "Expected a GPT model identifier" unless primary.match?(/\Agpt-[\w.-]+\z/)
      raise "Expected a Gemini model identifier" if gemini && !gemini.match?(/\Agemini-[\w.-]+\z/)
      raise "Expected a Claude model identifier" if claude && !claude.match?(/\Aclaude-[\w.-]+\z/)
      models = { "primary" => primary, "repeat" => primary, "gemini" => gemini, "claude" => claude }.compact
      plan = source.plan
      selected = BlindReview.assignment(plan, scope, models.keys + ["human"])
      raise "Choose a new batch" if File.exist?(root) || File.symlink?(root)
      FileUtils.mkdir_p(File.dirname(root), mode: 0o700)
      Dir.mktmpdir(".blind-", File.dirname(root)) do |tmp|
        dir = "#{tmp}/batch"
        Dir.mkdir(dir, 0o700)
        %w[private packets reports decisions].each { |name| Dir.mkdir("#{dir}/#{name}", 0o700) }
        rows = []
        plan.fetch("cells").group_by { |cell| cell.fetch("task") }.each do |task, cells|
          patches = {}
          group = cells.map do |cell|
            meta, diff = source.submission(cell)
            row = cell.merge(meta, "assigned" => selected.fetch(cell.fetch("cell_id")), "cases" => {})
            next row if diff.nil?
            raise "Patch checksum mismatch" unless Digest::SHA256.hexdigest(diff) == row.fetch("patch_sha256")
            if diff.empty?
              row["excluded"] = "empty_patch"
            elsif !diff.valid_encoding? || !diff.start_with?("diff --git ") ||
                  diff.match?(/GIT binary patch|^Binary files /) || BlindReview.paths(diff).empty?
              row["excluded"] = "unsupported_patch"
            elsif unsafe?(row, diff)
              row["excluded"] = "masking_risk"
            else
              patches[row.fetch("cell_id")] = diff
            end
            row
          end
          rows.concat(group)
          next if patches.empty?
          ticket, base = source.context(task, patches.values.flat_map { |p| BlindReview.paths(p) }.uniq)
          group.each do |row|
            diff = patches[row.fetch("cell_id")]
            next unless diff
            context = base.slice(*BlindReview.paths(diff)).sort.to_h
            packet = { "ticket" => ticket, "base_files" => context, "patch" => diff }
            if unsafe?(row, [ticket, *context.values].join("\n"))
              row["excluded"] = "masking_risk"
            elsif JSON.generate(packet).bytesize + 128 > MAX_INPUT_BYTES
              row["excluded"] = "over_budget"
            else
              row.fetch("assigned").each do |role|
                id = SecureRandom.hex(16)
                path = "#{dir}/packets/#{id}.json"
                BlindReview.write(path, packet.merge("case_id" => id))
                row["cases"][role] = { "id" => id, "sha256" => BlindReview.digest(path) }
              end
            end
          end
        end
        %w[rubric.md report.schema.json].each { |name| FileUtils.cp("#{__dir__}/#{name}", "#{dir}/private") }
        BlindReview.write("#{dir}/private/index.json",
          { "protocol" => BlindReview.protocol, "scope" => scope, "series" => plan.fetch("inputs").fetch("series"),
            "models" => models, "harnesses" => HARNESS.slice(*models.keys), "rows" => rows })
        File.rename(dir, root)
      end
      new(root)
    end

    def self.unsafe?(row, text)
      text.match?(MARKERS) || [row["trial"], row["cell_id"], row["mode"]].compact.any? { |token| text.include?(token) }
    end

    def jobs(role)
      raise "Reviewer not enabled in this batch" unless roles.include?(role)
      index.fetch("rows").filter_map { |row| row.fetch("cases")[role] }.sort_by { |entry| entry.fetch("id") }
    end

    def packet(job)
      path = "#{root}/packets/#{job.fetch("id")}.json"
      raise "Packet changed" unless BlindReview.digest(path) == job.fetch("sha256")
      data = BlindReview.read(path)
      raise "Wrong packet identity" unless data.fetch("case_id") == job.fetch("id")
      data
    end
  end
end
