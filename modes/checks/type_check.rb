# frozen_string_literal: true

require "base64"
require "digest"
require "fileutils"
require "json"
require "open3"
require "tmpdir"

# Run Sorbet on a disposable copy. Keep the initial project *after* task setup
# for comparisons with the same effective levels, never the upstream checkout.
module TypeCheck
  BASE = "/opt/verify/type-baseline"
  LEVELS = %w[ignore false true strict strong].freeze
  OMIT = %w[.git .agent .agents AGENTS.md sorbet log tmp storage].freeze
  module_function

  def copy(source, dest)
    (Dir.children(source) - OMIT).each do |item|
      FileUtils.cp_r(File.join(source, item), dest, dereference_root: false)
    end
    FileUtils.mkdir_p(%w[storage tmp log].map { |part| File.join(dest, part) })
  end

  def prepare
    FileUtils.mkdir_p(BASE)
    copy("/app", BASE)
    FileUtils.cp_r("sorbet", BASE)
  end

  def files(root)
    Dir.glob("**/*.rb", base: root, flags: File::FNM_DOTMATCH).sort.filter_map do |path|
      next if (OMIT + %w[vendor]).include?(path.split("/").first)
      name = File.join(root, path)
      next unless File.file?(name) && !File.symlink?(name)
      source = File.binread(name)
      sigil = source[/^\s*#\s*typed:\s*(ignore|false|true|strict|strong)\b/, 1]
      [path, { "sha" => Digest::SHA256.hexdigest(source), "sigil" => sigil,
        "signatures" => source.scan(/^\s*(?:#:\s*.*?->|sig\s*(?:\{|do\b))/).size,
        "untyped" => source.scan(/\bT\.untyped\b/).size, "unsafe" => source.scan(/\bT\.unsafe\b/).size }]
    end.to_h
  end

  def rank(level) = LEVELS.index(level) || 1

  def scope(before, current, saas:)
    changed = current.select { |p, data| before[p] != data }
    removed = before.keys - current.keys
    additions = changed.keys - before.keys
    renames = removed.filter_map do |from|
      to = additions.find { |p| current[p]["sha"] == before[from]["sha"] }
      [from, additions.delete(to)] if to
    end.to_h
    exclusions = {}
    levels = {}
    downgrades = []
    changed.each do |path, data|
      reason = case path
      when %r{\Asaas/} then "inactive_saas" unless saas
      end
      reason ||= case path.delete_prefix("saas/")
      when %r{\A(app|lib)/} then nil
      when %r{\Atest/} then "optional_tests"
      when %r{\Adb/.*schema\.rb\z} then "generated_schema"
      when %r{\Adb/.*migrate/} then "migration_input"
      else "outside_application"
      end
      if reason
        exclusions[path] = reason
        next
      end
      prior = before.dig(renames.key(path) || path, "sigil")
      level = data["sigil"]
      downgrades << path if rank(prior) > rank(level)
      levels[path] = LEVELS[[2, rank(level), rank(prior)].max]
    end
    { "changed_rb_files" => changed.size, "removed" => removed, "renames" => renames, "changed" => changed,
      "applicable" => levels.size, "excluded" => exclusions.size, "exclusions" => exclusions,
      "levels" => levels, "covered" => nil, "downgrades" => downgrades,
      "typed_true_or_above" => changed.count { |_, v| rank(v["sigil"]) >= 2 },
      "source_typed_applicable" => levels.count { |p, _| rank(changed[p]["sigil"]) >= 2 },
      "prior_signatures" => (changed.keys | removed).sum { |p| before.dig(p, "signatures").to_i },
      **%w[signatures untyped unsafe].to_h { |key| [key, changed.values.sum { |v| v[key] }] } }
  end

  def declarations
    Dir.glob("rbi/**/*.rbi", base: "sorbet").sort.each_with_object({}) do |path, data|
      current = "sorbet/#{path}"
      next if File.symlink?(current) || !File.file?(current)
      original = "#{BASE}/#{current}"
      next if File.file?(original) && FileUtils.compare_file(original, current)
      data[path] = Base64.strict_encode64(File.binread(current))
    end
  end

  def restore(root, declarations)
    declarations.each do |path, bytes|
      raise "Unsafe RBI path" unless path.match?(%r{\Arbi/(?:[^/]+/)*[^/]+\.rbi\z}) && (path.split("/") & %w[. ..]).empty?
      file = File.join(root, "sorbet", path)
      FileUtils.mkdir_p(File.dirname(file))
      raise "Linked RBI path" unless File.realpath(File.dirname(file)).start_with?("#{File.realpath(root)}/sorbet/") && !File.symlink?(file)
      File.binwrite(file, Base64.strict_decode64(bytes))
    end
  end

  def generate(root)
    # Always regenerate from the submitted tree and a fresh test database.
    FileUtils.rm_rf("#{root}/sorbet/rbi/dsl")
    with_bundle(root) do |env|
      %w[db:test:prepare db:migrate dsl].each do |step|
        cmd = step == "dsl" ? %w[tapioca dsl --environment test --workers 2] : ["rails", step]
        out, err, status = Open3.capture3(env, "bundle", "exec", *cmd, chdir: root)
        raise "#{step} failed: #{(err + out)[0, 340]}" unless status.success?
      end
    end
    Dir.glob("sorbet/rbi/dsl/**/*.rbi", base: root).sort.to_h do |p|
      [p, Digest::SHA256.file(File.join(root, p)).hexdigest]
    end
  end

  # The billing image has two local path gems rooted in /app. Bundler
  # otherwise attempts to rewrite the shared lock for each scratch tree.
  def with_bundle(root, overlay = "/opt/verify")
    Dir.mktmpdir("types-bundle") do |dir|
      gemfile = "#{dir}/Gemfile"
      FileUtils.cp("#{overlay}/Gemfile", gemfile)
      lock = File.read("#{overlay}/Gemfile.lock").gsub(%r{^  remote: /app/}) { "  remote: #{root}/" }
      File.write("#{gemfile}.lock", lock)
      env = { "BASE_GEMFILE" => File.join(root, ENV.fetch("VERIFY_BASE_GEMFILE", "Gemfile")),
        "BUNDLE_GEMFILE" => gemfile, "BUNDLE_FROZEN" => "false", "RAILS_ENV" => "test" }
      # Task setup or a submission may change the Gemfile. Resolve only
      # against gems in this image, then freeze that exact private lock.
      out, err, status = Open3.capture3(env, "bundle", "lock", "--local", chdir: root)
      raise "Local lock failed: #{(err + out)[0, 340]}" unless status.success?
      yield env.merge("BUNDLE_FROZEN" => "true")
    end
  end

  def scan(root, files, levels)
    Dir.mktmpdir do |temp|
      args = %W[bundle exec srb tc --track-untyped=everywhere --print=file-table-json:#{temp}/files.json]
      overrides = {}
      levels.each do |path, level|
        next unless files.key?(path) && files[path]["sigil"] != level
        (overrides[level] ||= []) << "./#{path}"
      end
      unless overrides.empty?
        File.write("#{temp}/overrides.yaml", overrides.map { |k, v| "#{k.inspect}: #{JSON.generate(v)}" }.join("\n") + "\n")
        args << "--typed-override=#{temp}/overrides.yaml"
      end
      out, err, status = with_bundle(root) { |env| Open3.capture3(env, *args, chdir: root) }
      findings = Findings.parse("sorbet", out + err)
      count = (out + err)[/^Errors: (\d+)/, 1]
      unless [0, 100].include?(status.exitstatus) && (status.success? || (count && count.to_i == findings.size))
        raise "Incomplete Sorbet output (#{status.exitstatus}): #{(out + err)[0, 300]}"
      end
      findings.each do |f|
        path = f["path"].delete_prefix("./")
        next unless files.key?(path)
        line = File.readlines(File.join(root, path))[f["line"] - 1]
        f["evidence"] = Digest::SHA256.hexdigest(line.strip) if line
      end
      table = JSON.parse(File.read("#{temp}/files.json")).fetch("files").to_h { |f| [f.fetch("path").delete_prefix("./"), f] }
      checked = levels.keys.intersection(files.keys).to_h { |p| [p, table[p]] }
      [findings, checked, status.exitstatus]
    end
  end

  def coverage
    before = files(BASE)
    current = files("/app")
    data = scope(before, current, saas: ENV["SAAS"] == "1")
    data.merge("user_rbi" => declarations)
  end

  def run
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    data = coverage
    result = { "checker" => "sorbet", "ok" => false, "findings" => [], "coverage" => data }
    begin
      data["rbi"] = "incomplete"
      data["config_changed"] = !FileUtils.compare_file("sorbet/config", "#{BASE}/sorbet/config")
      raise "Generated RBI modified" if data["user_rbi"].keys.any? { |p| p.match?(%r{\Arbi/(gems|dsl|shims)/}) && File.exist?("#{BASE}/sorbet/#{p}") }
      Dir.mktmpdir do |dir|
        copy("/app", dir)
        FileUtils.cp_r("#{BASE}/sorbet", dir)
        restore(dir, data["user_rbi"])
        generated = generate(dir)
        raise "No DSL definitions" if generated.empty?
        data["dsl"] = generated
        data["rbi"] = "fresh"
        levels = data["levels"]
        original = files(BASE)
        current = files(dir)
        raw, actual, result["exit_code"] = scan(dir, current, levels)
        data["actual"] = actual
        data["covered"] = actual.count { |p, f| f && rank(f.fetch("strict").downcase) >= rank(levels[p]) } unless levels.empty?
        raise "Incomplete effective type coverage" if data["covered"].to_i != levels.size
        initial = []
        if File.file?("/opt/verify/baseline.json")
          initial, prior, = scan(BASE, original, levels)
          raise "Incomplete original coverage" unless prior.all? { |p, f| f && rank(f.fetch("strict").downcase) >= rank(levels[p]) }
          data["prior_actual"] = prior
        end
        result["findings"] = Findings.subtract(raw, initial)
        data["baseline_count"] = initial.size
        data["raw_count"] = raw.size
        result["ok"] = result["findings"].empty?
      end
    rescue StandardError => e
      result["error"] = e.message[0, 500]
    end
    result.merge("duration_s" => (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start).round(3))
  end
end
