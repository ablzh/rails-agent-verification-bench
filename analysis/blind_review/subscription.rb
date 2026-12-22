# frozen_string_literal: true

require "open3"
require "timeout"
require_relative "batch"

module BlindReview
  class Paused < StandardError; end

  # Native CLI login stores are kept outside both the batch and temporary
  # project. Only the CLI reads its credentials. No inherited billing routes.
  class Subscription
    RESERVE = 5
    TIMEOUT = 600
    attr_reader :harness, :model, :version

    def initialize(role, model)
      @harness = HARNESS.fetch(role)
      @model = model
      @home = File.expand_path("~/.local/share/rails-blind-review/#{harness}")
      @binary = ENV.fetch("PATH").split(File::PATH_SEPARATOR).filter_map do |dir|
        path = File.join(dir, harness)
        path if dir.start_with?("/") && File.file?(path) && File.executable?(path)
      end.first
      raise "Missing #{harness} CLI" unless @binary
      raise "Set up the dedicated #{harness} subscription login first" unless File.directory?(@home)
      isolated do
        @version = capture("--version").strip.delete_prefix("codex-cli ")
        raise "Unknown #{harness} version" unless @version.match?(/\A\d+\.\d+\.\d+\z/)
      end
    end

    def check_profile!
      forbidden = %w[.codex/config.toml .codex/AGENTS.md .codex/hooks.json .agents .codex/skills/*
                     .gemini/GEMINI.md .gemini/antigravity-cli/mcp_config.json .gemini/antigravity-cli/hooks.json
                     .gemini/antigravity-cli/skills/* .config/gcloud/application_default_credentials.json]
      raise "Review profile contains extra configuration" unless Dir.glob(forbidden, base: @home).empty?
      return unless harness == "agy"

      settings = "#{@home}/.gemini/antigravity-cli/settings.json"
      return unless File.exist?(settings)
      keys = BlindReview.read(settings).keys
      raise "Custom billing or tool settings in Antigravity profile" if
        (keys & %w[modelProvider apiKey hooks mcpServers env]).any?
    end

    def isolated
      check_profile!
      Dir.mktmpdir("masked-review-") do |dir|
        @dir = dir
        yield
      ensure
        @dir = nil
      end
    end

    def run(*args, timeout: 45)
      env = { "HOME" => @home, "TMPDIR" => @dir, "NO_COLOR" => "1", "LANG" => "en_US.UTF-8",
              "PATH" => "/usr/bin:/bin:/usr/sbin:/sbin" }
      env["CODEX_HOME"] = "#{@home}/.codex" if harness == "codex"
      Open3.popen2(env, @binary, *args, unsetenv_others: true, chdir: @dir, pgroup: true, err: File::NULL) do |input, output, child|
        Timeout.timeout(timeout) do
          value = yield input, output
          input.close
          raise "#{harness} exited unsuccessfully" unless child.value.success?
          value
        end
      ensure
        if child&.alive?
          begin
            Process.kill("KILL", -child.pid)
          rescue Errno::ESRCH
            # Already stopped.
          end
        end
      end
    rescue Timeout::Error
      raise "#{harness} timed out"
    end

    def capture(*args)
      run(*args) do |input, output|
        input.close
        output.read
      end
    end

    def self.quota!(percentages)
      unless !percentages.empty? && percentages.all? { |p| p.is_a?(Numeric) && p.between?(0, 100) }
        raise "Missing or malformed subscription quota"
      end
      raise Paused, "Subscription quota at or below #{RESERVE}% reserve" if percentages.min <= RESERVE
      percentages
    end

    def self.parse(raw)
      JSON.parse(raw)
    rescue JSON::ParserError
      raise "Malformed CLI JSON"
    end

    def response(id, usage, report)
      counts = usage.values_at("input_tokens", "output_tokens")
      raise "Missing usage" unless counts.all? { |n| n.is_a?(Integer) && n >= 0 }
      raise "Missing conversation ID" unless id.is_a?(String) && !id.empty?
      { "id" => id, "model" => model, "usage" => usage, "report" => report }
    end
  end
end
