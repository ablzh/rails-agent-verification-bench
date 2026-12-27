# frozen_string_literal: true

require_relative "check_environment"

module Replay
  CHECKERS = %w[database_consistency archspec rubocop_rails brakeman].freeze
  LEGACY = /live_database|rollback_attempts|rolled_back_and_reapplied/
  module_function

  # Start over for each measurement. In particular, neither a previous visible
  # suite nor another migration should change the database we are testing.
  def with_submission(task, contents, prepare_types: false)
    CheckEnvironment.offline(task) do |env|
      patch = Lemans::Trial::Patch.new(task, env)
      patch.seal!
      if prepare_types
        CheckEnvironment.install(env, task)
        CheckEnvironment.types(env)
        env.exec!("rm -rf /app/sorbet")
      end
      patch.replay!([contents])
      yield env, patch
    end
  end

  def rollout(checks)
    measured = checks.select { |name, _| LEGACY.match?(name) }
    raise "Missing legacy checks" unless measured.size == 3
    { status: measured.values.all?("pass") ? "pass" : "fail", checks: measured }
  end

  # The standalone rollout probe is only for explicit Docker diagnostics.
  def grade(task, contents, legacy: false)
    if legacy
      raise "Legacy check only applies to ft-account-id-rollout" unless task.name == "ft-account-id-rollout"
      task = Lemans::Config.load_file(task.config.root).tasks.find { |t| t.name == "ft-account-id-rollout" }
      task.verifier.command = "ruby -Itest -report-lemans /tests/verification_test.rb"
    end
    files = {}
    with_submission(task, contents) do |env, patch|
      res = Lemans::Trial::Verifier.new(task, env, patch).verify! do |file, path|
        files[path] = JSON.parse(file.read) if %w[evidence.json checks.json].include?(path)
      end
      checks = files.dig("checks.json", "checks")
      return rollout(checks) if legacy
      evidence = files.fetch("evidence.json")
      raise "Missing visible evidence" unless [0, 1].include?(evidence["visible_exit"])
      { status: "measured", reward: res.reward, visible_exit: evidence["visible_exit"], checks: checks }
    end
  rescue StandardError => e
    { status: "unknown", error: "#{e.class}: #{e.message[0, 250]}" }
  end

  def visible(task, contents)
    with_submission(task, contents) do |env, patch|
      patch.restore_baseline!(task.verifier.restore_paths)
      result = env.exec("bin/rails test", timeout: task.verifier.timeout)
      raise "Interrupted suite (exit #{result.exit_code})" unless [0, 1].include?(result.exit_code)
      { status: "measured", visible_exit: result.exit_code }
    end
  rescue StandardError => e
    { status: "unknown", error: "#{e.class}: #{e.message[0, 250]}" }
  end

  def hook_findings(task, contents)
    with_submission(task, contents) do |env, patch|
      patch.restore_baseline!(task.verifier.restore_paths)
      CheckEnvironment.install(env, task)
      CheckEnvironment.run(env, ["rubocop_rails"])
    end
  rescue StandardError => e
    [{ "checker" => "rubocop_rails", "error" => e.message[0, 250] }]
  end

  def checks(task, contents, names: CHECKERS, from_schema: false, declarations: {})
    common = CHECKERS & names
    raise "Invalid replay selection" if names.empty? || (names - common - ["sorbet"]).any?
    raise "Schema replay only applies to Database Consistency" if from_schema && names != ["database_consistency"]
    typed = names.include?("sorbet")
    with_submission(task, contents, prepare_types: typed) do |env, patch|
      patch.restore_baseline!(task.verifier.restore_paths)
      CheckEnvironment.install(env, task) unless typed
      results = []
      if typed
        begin
          Dir.mktmpdir do |dir|
            path = File.join(dir, "user-rbi.json")
            File.write(path, JSON.generate(declarations))
            env.upload(path, "/run/user-rbi.json")
          end
          env.exec!(%q{test ! -e sorbet && test ! -L sorbet && cp -a /opt/verify/type-baseline/sorbet . &&
            ruby -r/opt/verify/checks/type_check -e 'TypeCheck.restore("/app", JSON.parse(File.read("/run/user-rbi.json")))'})
          results.concat(CheckEnvironment.run(env, ["sorbet"]))
        rescue StandardError => e
          results << { "checker" => "sorbet", "error" => e.message[0, 250] }
        ensure
          env.exec!("rm -rf /app/sorbet")
        end
      end
      unless common.empty?
        env.exec!(from_schema ? "bin/rails db:test:prepare" : "RAILS_ENV=test bin/rails db:migrate", timeout: 180)
        results.concat(CheckEnvironment.run(env, common))
      end
      { status: results.any? { |r| r["error"] } ? "unknown" : "measured", checkers: results }
    end
  rescue StandardError => e
    { status: "unknown", error: "#{e.class}: #{e.message[0, 250]}" }
  end
end
