# frozen_string_literal: true

require_relative "modes"
require_relative "results"

module Series
  # FS.fetch sees read roots, but FS.read_artifact normally only looks under
  # its write root. Route reads of the earlier trial back to its own store.
  class AttemptStore < Lemans::Stores::FS
    def initialize(root, previous = nil)
      super(root, *Array(previous), filterer: Lemans::SecretsFilter.default)
      @previous = Lemans::Stores::FS.new(previous) if previous
      @ids = @previous ? @previous.fetch.map(&:id) : []
    end

    def artifacts(result)
      @ids.include?(result.id) ? @previous.artifacts(result) : super
    end

    def read_artifact(result, name)
      @ids.include?(result.id) ? @previous.read_artifact(result, name) : super
    end
  end

  ROOT = VerificationModes::ROOT
  VERSIONS = YAML.safe_load_file(File.join(ROOT, "versions.yml"))
  QUOTA = /(?:quota (?:has been )?exceeded|quota exhausted|rate.?limit|HTTP 429|RESOURCE_EXHAUSTED|too many requests|model quota)/i
  module_function

  def files(root, globs)
    Dir.glob(globs, base: root).sort.filter_map do |rel|
      file = File.join(root, rel)
      raise "Linked input #{rel}" if File.symlink?(file)
      [rel, Digest::SHA256.file(file).hexdigest] if File.file?(file)
    end.to_h
  end

  def inputs(config, plan)
    runtime = VERSIONS.fetch("runtime")
    raise "Wrong model" unless plan["model"] == runtime["model"]
    raise "Wrong timeout" unless config.agent.timeout == runtime["trial_timeout_minutes"] * 60
    net = config.agent.environment.network
    raise "Wrong network" unless net.allowlist? && net.hosts.sort == VERSIONS.fetch("model_hosts").sort
    code = files(ROOT, %w[bin/* lib/**/*.rb docker/* modes/**/* Gemfile Gemfile.lock versions.yml])
    raise "Changed frozen text" unless code.slice(*VERSIONS["frozen_digests"].keys) == VERSIONS["frozen_digests"]
    raise "Changed grading code" unless Digest::SHA256.file(config.root.join("verification/grade.rb")).hexdigest == code["lib/grade.rb"]
    raise "Wrong task set" unless config.tasks.size == 20 &&
      config.tasks.map(&:name).sort == VerificationModes::STRATA.values.flat_map { |s| s["tasks"].map { |x| x["id"] } }.sort
    checks = {}
    browser_tasks = []
    config.tasks.each do |task|
      raise "Invalid task isolation" unless task.environment.network.to_h["mode"] == "none" &&
        task.verifier.environment.network.to_h["mode"] == "none" && task.verifier.restore_paths == ["bin"] &&
        task.verifier.command == "ruby /tests/grade.rb" && task.environment_image.name.match?(/\Asha256:[0-9a-f]{64}\z/)
      path = CheckEnvironment.baseline_path(task)
      raise "Missing or stale baseline #{task.name}" unless path.file? && JSON.parse(path.read)["id"] == CheckEnvironment.input_id(task)
      browser_tasks << task.name if task.dir.join("verification_test.rb").read.include?("application_system_test_case")
      checks[task.name] = Lemans::Trial::Verifier::TestScanner.for(task).tests.sort
    end
    gem_dir = Gem::Specification.find_by_name("lemans").gem_dir
    raise "Wrong Lemans revision" unless File.read(File.join(ROOT, "Gemfile.lock")).include?(VERSIONS.dig("benchmark", "lemans_commit"))
    spec = { "profile" => config.digest, "tasks" => config.tasks.to_h { |t| [t.name, t.digest] },
             "images" => config.environment.profiles.transform_values(&:image),
             "code" => code, "bench" => files(config.root, %w[bench.yml verification/**/* tasks/**/* baselines/*.json]),
             "lemans" => Digest::SHA256.hexdigest(JSON.generate(files(gem_dir, %w[lib/**/* examples/antigravity.rb examples/antigravity/**/*]))),
             "ruby" => RUBY_DESCRIPTION, "agy" => runtime.fetch("agy_cli"), "tests" => checks, "browser_tasks" => browser_tasks.sort }
    spec["series"] = Digest::SHA256.hexdigest(JSON.generate([plan.except("inputs"), spec]))
    spec
  end

  def bind!(plan, path, config, dir)
    current = inputs(config, plan)
    if plan.key?("inputs")
      raise "Series inputs changed, do not mix runs" unless plan["inputs"] == current
    else
      raise "Existing runs are not bound to this schedule" if File.directory?(dir) && !Dir.empty?(dir)
      plan["inputs"] = current
      File.write("#{path}.tmp", JSON.pretty_generate(plan))
      File.rename("#{path}.tmp", path)
    end
  end

  def wait_for_quota(config, threshold)
    loop do
      limits = Provider.quota(config)
      puts "#{Time.now.utc.iso8601} #{limits.map { |l| "#{l[:label]} #{l[:remaining_pct]}%" }.join(", ")}"
      depleted = limits.select { |l| l[:remaining_pct] <= threshold }
      return if depleted.empty?
      at = depleted.map { |l| Time.iso8601(l.fetch(:reset_at)) }.max + 60
      raise "Stale quota reset" unless at > Time.now
      puts "Paused until #{at.utc.iso8601}"
      sleep [at - Time.now, 1].max
    end
  end

  def action(result, attempts, maximum)
    return :start if attempts.zero? && result.empty?
    raise "Interrupted attempt without result" if result.empty?
    return :done if result.dig("outcome", "scored")
    name, detail = result.fetch("outcome").values_at("name", "detail")
    return :reverify if name == "verifier_error" && attempts <= maximum
    return :quota if name == "agent_error" && detail.to_s.match?(QUOTA) && attempts <= maximum
    raise "Unresolved #{name} after #{attempts} attempts. Evidence retained."
  end

  def run_cell(options, plan, cell)
    root = options.fetch(:runs_dir)
    dir = Results.cell_dir(root, cell)
    FileUtils.mkdir_p(dir)
    loop do
      previous_dir, previous = Results.primary(root, cell, plan)
      paths = Dir.glob("#{dir}/attempt-*").sort
      if paths.any? && (!previous_dir || File.expand_path("../..", previous_dir) != paths.last)
        raise "Interrupted or out-of-order attempt in #{dir}"
      end
      op = action(previous, paths.size, options.fetch(:max_quota_retries))
      break if op == :done
      config = Lemans::Config.load_file(options.fetch(:bench))
      config.load_options(agent: cell["mode"], model: plan["model"], concurrency: 1)
      task = config.tasks.find { |t| t.name == cell["task"] }
      unless op == :reverify
        sleep 60 if op == :quota
        wait_for_quota(config, options.fetch(:min_quota))
      end
      raise "Series changed while waiting" unless inputs(config, plan) == plan.fetch("inputs")
      path = File.join(dir, format("attempt-%03d", paths.size + 1))
      Dir.mkdir(path, 0o700)
      File.write("#{path}/attempt.json", JSON.pretty_generate(cell.merge("series" => plan.dig("inputs", "series"),
        "action" => op.to_s, "started" => Time.now.utc.iso8601, "parent_trial" => previous["trial"])))
      puts "#{Time.now.utc.iso8601} #{cell["cell_id"]} #{op} attempt #{paths.size + 1}"
      store = AttemptStore.new(path, paths.last)
      store.setup
      restart = {}
      if op == :reverify
        prior = store.fetch.find { |r| r.id == previous.fetch("trial") }
        raise "Missing original work" unless prior && File.file?("#{previous_dir}/agent.patch")
        restart = { restart_from: prior, restart_mode: :reverify }
      end
      result = Lemans::Runner::Task.new(plan["model"], task, index: 1, store: store, **restart).run
      if op == :reverify
        %w[mode_meta.json critic.json critic_session.json critic_initial.patch revision.log hooks verify].each do |name|
          from = File.join(previous_dir, name)
          to = File.join(path, plan["model"], result.id, name)
          FileUtils.cp_r(from, to) if File.exist?(from) && !File.exist?(to)
        end
        raise "Reverification changed patch" unless FileUtils.compare_file("#{previous_dir}/agent.patch", File.join(path, plan["model"], result.id, "agent.patch"))
      end
      puts "#{Time.now.utc.iso8601} trial=#{result.id} status=#{result.status} reward=#{result.reward.inspect}"
      Results.export(root, options[:csv_out], plan)
    end
  end
end
