# frozen_string_literal: true

require_relative "run_control"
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

    # Lemans warns and continues on a missing artifact. Refuse to finalize
    # an attempt if its archived submission could differ from what was graded.
    def save_artifact(result, contents, path:, **)
      digest = Digest::SHA256.hexdigest(contents) if path == "agent.patch" && contents.is_a?(String)
      saved = super
      @lost = true unless saved && (!digest || Digest::SHA256.file(saved).hexdigest == digest)
      saved
    end

    def lost? = @lost

    def artifacts(result)
      @ids.include?(result.id) ? @previous.artifacts(result) : super
    end

    def read_artifact(result, name)
      @ids.include?(result.id) ? @previous.read_artifact(result, name) : super
    end
  end

  ROOT = VerificationModes::ROOT
  VERSIONS = YAML.safe_load_file(File.join(ROOT, "versions.yml"))
  MODEL = VERSIONS.fetch("runtime").fetch("model")
  module_function

  def files(root, globs)
    Dir.glob(globs, base: root).sort.filter_map do |rel|
      file = File.join(root, rel)
      raise "Linked input #{rel}" if File.symlink?(file)
      [rel, Digest::SHA256.file(file).hexdigest] if File.file?(file)
    end.to_h
  end

  def validate_model!(plan)
    return if plan["model"] == MODEL
    cells = plan.fetch("cells", [])
    return if plan["model"] == "gemini-helium-low" && plan["pilot"] &&
      plan["reps"] == 1 && plan["total"] == 6 &&
      cells.map { |c| c["mode_num"] }.sort == (1..6).to_a &&
      cells.all? { |c| c["task"] == plan["pilot"] && c["rep"] == 1 }

    raise RunControl::Failure, "Wrong model for this schedule. Low reasoning is restricted to isolated pilots."
  end

  def inputs(config, plan)
    validate_model!(plan)
    runtime = VERSIONS.fetch("runtime")
    raise "Wrong timeout" unless config.agent.timeout == runtime["trial_timeout_minutes"] * 60
    net = config.agent.environment.network
    raise "Wrong network" unless net.allowlist? && net.hosts.sort == VERSIONS.fetch("model_hosts").sort
    code = files(ROOT, %w[bin/* lib/**/*.rb docker/* modes/**/* Gemfile Gemfile.lock versions.yml])
    raise "Changed frozen text" unless code.slice(*VERSIONS["frozen_digests"].keys) == VERSIONS["frozen_digests"]
    %w[grade.rb drop_frame.rb].each do |file|
      installed = config.root.join("verification", file)
      raise "Changed grading code" unless installed.file? && Digest::SHA256.file(installed).hexdigest == code["lib/#{file}"]
    end
    schemas = JSON.parse(config.root.join("verification/schemas.json").read)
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
      test_file = task.dir.join("verification_test.rb")
      schema = schemas.fetch(Digest::SHA256.file(test_file).hexdigest)
      raise "Wrong browser synchronization" unless schema.fetch("wait_for_drop_frame", false) == (task.name == "ft-card-drop-settled-landing")
      browser_tasks << task.name if test_file.read.include?("application_system_test_case")
      checks[task.name] = Lemans::Trial::Verifier::TestScanner.for(task).tests.sort
    end
    browser_ids = VerificationModes::STRATA.values.flat_map { |s| s.fetch("tasks") }.filter_map { |t| t.fetch("id") if t["browser"] }
    raise "Inconsistent browser subset" unless browser_tasks.size == 4 && browser_tasks.sort == browser_ids.sort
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
      QuotaContinuation.verify!(plan, path, dir)
      raise RunControl::Failure, "Series inputs changed, do not mix runs" unless QuotaContinuation.matching_inputs?(plan, current)
    else
      raise RunControl::Failure, "Existing runs are not bound to this schedule" if File.directory?(dir) && !Dir.empty?(dir)
      plan["inputs"] = current
      File.write("#{path}.tmp", JSON.pretty_generate(plan))
      File.rename("#{path}.tmp", path)
    end
  end

  def action(result, attempts, maximum, quota: nil)
    return :start if attempts.zero? && result.empty?
    raise "Interrupted attempt without result" if result.empty?
    return :done if result.dig("outcome", "scored")
    name = result.fetch("outcome").fetch("name")
    return :reverify if name == "verifier_error" && attempts <= maximum
    return :reverify if name == "agent_error" && quota == :deadline && attempts == 1 && maximum.positive?
    return :quota if name == "agent_error" && quota == :quota && attempts <= maximum
    if name == "agent_error" && quota == :ambiguous
      raise RunControl::Failure, "Unconfirmed CLI interruption. No grade or retry. Inspect timeout_quota.json and session logs."
    end
    label = Lemans::Result::Outcome::ALL.map(&:to_s).include?(name) ? name : "outcome"
    raise RunControl::Failure, "Unresolved #{label} after #{attempts} attempts. Evidence retained."
  end

  # Build the two CSV views once. After each attempt only this cell changes.
  # Never pass a row, raw diagnostic, transcript or grade to the terminal.
  class History
    attr_reader :stats

    def initialize(options, plan)
      @root, @csv, @limit = options.values_at(:runs_dir, :csv_out, :max_quota_retries)
      @plan = plan
      @rows, @attempts, @last = {}, {}, {}
      @stats = { total: plan.fetch("total"), modes: Array.new(6, 0),
                 seconds: 0, retries: 0, interruptions: 0, errors: 0 }
      plan.fetch("cells").each { |cell| read(cell) }
    end

    def next_attempt(cell)
      id = cell["cell_id"]
      dir, result, quota = @last.fetch(id)
      count = @attempts.fetch(id).size
      [Series.action(result, count, @limit, quota:), count + 1, dir, result]
    end

    def pending(only_rep = nil)
      cells = @plan.fetch("cells").reject { |cell| next_attempt(cell).first == :done }
      if only_rep && cells.first && cells.first["rep"] != only_rep
        raise RunControl::Failure, "Resume the registered schedule in order without --rep."
      end
      cells.select! { |c| c["rep"] == only_rep } if only_rep
      cells
    end

    def read(cell)
      @dirty = true
      id = cell.fetch("cell_id")
      base = Results.cell_dir(@root, cell)
      paths = Dir.glob("#{base}/attempt-*").sort
      records = Results.records(@root, cell, @plan)
      prior_count = @attempts.fetch(id, []).size
      raise unless paths.size == records.size && (!@last.key?(id) || paths.size == prior_count + 1)
      quota = nil
      @attempts[id] = records.each_with_index.map do |(dir, result), i|
        path = paths[i]
        attempt = Results.read("#{path}/attempt.json")
        previous = i.zero? ? {} : records[i - 1].last
        op = Series.action(previous, i, @limit, quota:)
        raise unless op != :done && path == File.join(base, format("attempt-%03d", i + 1)) &&
          dir == File.join(path, @plan["model"], result.fetch("trial")) &&
          attempt["action"] == op.to_s && attempt["parent_trial"] == previous["trial"] &&
          Results.read("#{path}/saved.json") == Series.receipt(dir, result.fetch("trial"))
        quota = nil
        if result.dig("outcome", "name") == "agent_error" && result.dig("outcome", "scored") == false
          quota = if QuotaContinuation.historical_interruption?(@plan, cell, path)
            :quota
          elsif QuotaContinuation.historical_deadline?(@plan, cell, path)
            QuotaContinuation.verify_deadline_source!(dir)
            :deadline
          else
            VerificationModes::TimeoutQuota.archived_decision(dir)
          end
        end
        if i >= prior_count
          @stats[:retries] += 1 if i.positive?
          unless result.dig("outcome", "scored")
            key = quota == :quota ? :interruptions : :errors
            @stats[key] += 1
          end
        end
        Results.attempt_row(cell, path, attempt, result)
      end
      dir, result = records.last || [nil, {}]
      @last[id] = [dir, result, quota]
      @rows[id] = Results.row(@root, cell, @plan, [dir, result])
      if result.dig("outcome", "scored")
        @stats[:modes][cell.fetch("mode_num") - 1] += 1
        @stats[:seconds] += result.fetch("duration")
      end
    rescue StandardError
      raise RunControl::Failure, "Incomplete, inconsistent or duplicate attempt for #{id}. Inspect the evidence before resuming."
    end

    def export
      return unless @dirty
      Results.write_csv(@root, @csv, @plan, @rows.values, @attempts)
      @dirty = false
    end
  end

  EVIDENCE = %w[agent.result.json agent.log mode_meta.json critic.json critic_session.json critic_initial.patch
                critic.log revision.log phases.json timeout_quota.json types.json resources.json preflight.json
                first.patch final.patch feedback.txt delivery.json hooks verify].freeze

  def receipt(dir, id)
    receipt = { "trial" => id, "result_sha256" => Digest::SHA256.file("#{dir}/result.json").hexdigest }
    patch = "#{dir}/agent.patch"
    receipt["patch_sha256"] = Digest::SHA256.file(patch).hexdigest if File.file?(patch)
    receipt["artifacts"] = files(dir, EVIDENCE + %w[hooks/**/* verify/**/* evidence.json checks.json])
    checks = "#{dir}/timeout_quota.json"
    receipt["timeout_quota_sha256"] = Digest::SHA256.file(checks).hexdigest if File.file?(checks)
    receipt
  end

  RETRY_DELAY = 60
  RESET_GRACE = 60

  def wait_for_quota(config, threshold, run)
    until run.stopping?
      run.event(:phase, phase: :checking)
      limits = Provider.quota(config)
      Provider.validate_quota!(limits, Time.now.utc)
      run.event(:quota, windows: limits, measured: Time.now.to_i)
      depleted = limits.select { |l| !l[:disabled] && l[:remaining_pct] <= threshold }
      return limits if depleted.empty?
      at = depleted.map { |l| Time.iso8601(l.fetch(:reset_at)) }.max + RESET_GRACE
      run.event(:waiting, until_at: at.to_i, reason: :quota)
      return false if run.stopping?([at - Time.now, 0].max)
    end
    false
  rescue Provider::QuotaError => error
    raise RunControl::Failure, error.message
  rescue StandardError
    raise RunControl::Failure, "Gemini quota or preflight unavailable. Check both reset times, subscription and sandbox."
  end

  def run(options, plan, control)
    begin
      bind!(plan, options[:schedule], Lemans::Config.load_file(options[:bench]), options[:runs_dir])
    rescue RunControl::Failure
      raise
    rescue StandardError
      raise RunControl::Failure, "Cannot verify series inputs. Check bench, model, frozen files and baselines."
    end
    history = History.new(options, plan)
    control.event(:history, model: plan.fetch("model"), **history.stats)
    pending = history.pending(options[:only_rep])
    pending = pending.take(options[:limit]) if options[:limit]
    pending.each do |cell|
      break if control.stopping?
      run_cell(options, plan, cell, history, control)
    end
    history.export
  end

  # Observe the pinned Lemans phase boundaries on this task alone.
  module Phases
    def phase_started(name, ...)
      VerificationModes.phase(name) unless name == :agent
      super
    end

    def phase_finished(name, ...)
      super.tap { VerificationModes.phase(:submission) if name == :agent }
    end
  end

  def run_cell(options, plan, cell, history, control)
    base = Results.cell_dir(options.fetch(:runs_dir), cell)
    loop do
      op, number, previous_dir, previous = history.next_attempt(cell)
      return if op == :done || control.stopping?
      control.event(:trial, task: cell["task"], mode: cell["mode_num"], rep: cell["rep"], attempt: number, action: op)
      config = Lemans::Config.load_file(options.fetch(:bench))
      config.load_options(agent: cell["mode"], model: plan["model"], concurrency: 1)
      task = config.tasks.find { |t| t.name == cell["task"] }
      if op == :quota
        control.event(:waiting, until_at: Time.now.to_i + RETRY_DELAY, reason: :retry)
        return if control.stopping?(RETRY_DELAY)
      end
      preflight = wait_for_quota(config, options.fetch(:min_quota), control) unless op == :reverify
      return unless op == :reverify || preflight
      return if control.stopping?
      current = inputs(config, plan)
      raise RunControl::Failure, "Series inputs changed while waiting" unless QuotaContinuation.matching_inputs?(plan, current)
      if [:quota, :reverify].include?(op) && QuotaContinuation.registered?(plan)
        QuotaContinuation.verify!(plan, options.fetch(:schedule), options.fetch(:runs_dir))
        receipt_path = File.expand_path("../../saved.json", previous_dir)
        raise RunControl::Failure, "Attempt evidence changed while waiting" unless
          Results.read(receipt_path) == receipt(previous_dir, previous.fetch("trial"))
      end
      path = File.join(base, format("attempt-%03d", number))
      reserved = control.reserve do
        FileUtils.mkdir_p(base)
        Dir.mkdir(path, 0o700)
        File.write("#{path}/attempt.json", JSON.pretty_generate(cell.merge("series" => current.fetch("series"),
          "action" => op.to_s, "started" => Time.now.utc.iso8601, "parent_trial" => previous["trial"])))
      end
      return unless reserved
      control.event(:phase, phase: :starting)
      perform(plan["model"], task, path, op, previous_dir, previous, control, preflight)
      history.read(cell)
      history.export
      control.event(:saved, **history.stats)
    end
  end

  def perform(model, task, path, op, previous_dir, previous, control, preflight)
    parent = File.expand_path("../..", previous_dir) if op == :reverify
    store = AttemptStore.new(path, parent)
    store.setup
    restart = {}
    if op == :reverify
      prior = store.fetch.find { |r| r.id == previous.fetch("trial") }
      raise RunControl::Failure, "Missing original work" unless prior && task.steps == 1 && File.file?("#{previous_dir}/agent.patch")
      raw_status = Results.read("#{previous_dir}/agent.result.json")["outcome"]
      if raw_status == "agent_error"
        QuotaContinuation.verify_deadline_source!(previous_dir)
        if prior.outcome.agent_error?
          # No verifier ran on the interrupted source. Select the only step
          # on this in-memory object without inventing a verifier phase.
          prior.define_singleton_method(:restart_step) do |mode|
            raise "Verification only" unless mode == :reverify
            1
          end
        end
      end
      raise RunControl::Failure, "Unverified restart" unless prior.restart_step(:reverify) == 1
      # Lemans falls back to :completed for an unscored source. Restore
      # the original timeout on this in-memory copy for session verification.
      if %w[agent_timeout agent_error].include?(raw_status)
        prior.completed!(:agent_timeout, prior.usage)
      end
      restart = { restart_from: prior, restart_mode: :reverify }
    end
    job = Lemans::Runner::Task.new(model, task, index: 1, store: store, **restart)
    job.result.extend(Phases)
    Thread.current[:verification_control] = control
    Thread.current[:verification_preflight] = preflight
    result = job.run
    control.event(:phase, phase: :saving)
    dir = File.join(path, model, result.id)
    if op == :reverify
      EVIDENCE.each do |name|
        from = File.join(previous_dir, name)
        to = File.join(dir, name)
        FileUtils.cp_r(from, to) if File.exist?(from) && !File.exist?(to)
      end
      inputs = EVIDENCE + %w[hooks/**/* verify/**/*]
      raise RunControl::Failure, "Reverification changed agent evidence" unless files(previous_dir, inputs) == files(dir, inputs)
      raise RunControl::Failure, "Reverification changed patch" unless FileUtils.compare_file("#{previous_dir}/agent.patch", "#{dir}/agent.patch")
    end
    raise RunControl::Failure, "Missing or changed artifact. Inspect the archived attempt." if store.lost?
    File.write("#{path}/saved.json", JSON.generate(receipt(dir, result.id)))
  ensure
    Thread.current[:verification_preflight] = nil
    Thread.current[:verification_control] = nil
  end
end
