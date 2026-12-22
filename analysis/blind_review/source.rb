# frozen_string_literal: true

require "shellwords"
require_relative "batch"
require_relative "../../lib/check_environment"
require_relative "../../lib/results"

module BlindReview
  # Only preparation touches the bench. Reconstruct original source inside the
  # pinned offline environment, before any solver instructions or patch exist.
  class Source
    attr_reader :plan

    def initialize(schedule, runs, bench)
      @plan = BlindReview.read(schedule)
      inputs = plan.fetch("inputs")
      digest = Digest::SHA256.hexdigest(JSON.generate([plan.except("inputs"), inputs.except("series")]))
      raise "Unbound or changed series" unless inputs.fetch("series") == digest
      raise "Wrong solver" unless plan["model"] == YAML.safe_load_file("#{ROOT}/versions.yml").dig("runtime", "model")
      @runs = File.realpath(runs)
      @config = Lemans::Config.load_file(bench)
      raise "Bench profile mismatch" unless @config.digest == inputs.fetch("profile")
      @tasks = @config.tasks.to_h { |task| [task.name, task] }
      plan.fetch("cells").map { |c| c.fetch("task") }.uniq.each do |name|
        task = @tasks.fetch(name)
        raise "Task changed" unless inputs.fetch("tasks").fetch(name) == task.digest
      end
    end

    def submission(cell)
      dir, result = Results.primary(@runs, cell, plan)
      unless result.dig("outcome", "scored")
        return [{ "excluded" => dir ? "unfinished" : "missing" }, nil]
      end
      file = "#{dir}/agent.patch"
      raise "Unexpected patch path" unless File.realpath(file) == file
      patch = File.binread(file).force_encoding("UTF-8")
      sha = Digest::SHA256.hexdigest(patch)
      audit = BlindReview.read("#{dir}/audit.json")
      raise "Stale or incomplete audit" unless audit.values_at("trial", "patch_sha256") == [result.fetch("trial"), sha] &&
        %w[measured unknown].include?(audit["status"])
      [{ "trial" => result.fetch("trial"), "patch_sha256" => sha }, patch]
    end

    def context(name, paths)
      task = @tasks.fetch(name)
      # Read tracked text only. Never interpolate diff paths into commands.
      script = <<~'RUBY'
        require "json"
        names = IO.popen(%w[git ls-files -z -- app lib config db test saas], &:read).split("\0")
        abort unless $?.success?
        sources = {}
        names.each do |path|
          next unless path.match?(%r{\A(?:saas/)?(?:app|lib|config|db|test)/.*\.(?:rb|erb|js|css|yml|rake|html)\z})
          next if path.match?(%r{(?:^|/)(?:credentials|secrets|master\.key|\.env|verification_test)})
          next unless File.file?(path) && File.realpath(path) == File.join(Dir.pwd, path)
          data = File.read(path, encoding: "UTF-8")
          sources[path] = data if data.valid_encoding? && !data.include?("\0")
        end
        File.write("/tmp/base.json", JSON.generate(sources))
      RUBY
      Dir.mktmpdir("review-context-") do |dir|
        CheckEnvironment.offline(task) do |env|
          env.exec!("cd /app && ruby -e #{Shellwords.escape(script)}", timeout: 60)
          env.download("/tmp/base.json", "#{dir}/base.json")
        end
        [task.instruction, BlindReview.read("#{dir}/base.json").slice(*paths)]
      end
    end
  end
end
