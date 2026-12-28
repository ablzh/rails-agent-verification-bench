# frozen_string_literal: true

require_relative "sandbox"
require "shellwords"
require "time"

module Provider
  # Lemans normally falls back to GEMINI_API_KEY if it cannot find OAuth.
  # Apply the same policy to the original call, critic and resumed conversation.
  module Subscription
    def install(task, env)
      raise "Use a subscription" if @api_key || @auth_file != Provider.auth_file
      runtime = VerificationModes::RUNTIME
      env.exec!("echo '#{runtime.fetch("agy_linux_arm64_sha256")}  /usr/local/bin/agy' | sha256sum -c -")
      super
      raise "Unexpected agy version" unless @version == runtime.fetch("agy_cli")
    end

    def run(task, env, **)
      super.tap do
        sha = VerificationModes::RUNTIME.fetch("agy_linux_arm64_sha256")
        env.exec!("test \"$(agy --version)\" = #{@version.shellescape} && echo '#{sha}  /usr/local/bin/agy' | sha256sum -c -")
      end
    end

    private

    def auth_files = [Provider.auth_file]

    def subscription_command(args, workspace:)
      settings = JSON.generate(useG1Credits: false, allowNonWorkspaceAccess: workspace)
      config = AntigravityAgent::Session::CONFIG
      command = args.insert(2, "--settings", settings).shelljoin
      "printf '%s' '#{settings}' > #{config}/settings.json && " \
        "#{Provider.run_as_solver(AntigravityAgent::Session::HOME_DIR, command)}"
    end
  end

  module_function

  def auth_file
    base = File.join(Dir.home, ".gemini/antigravity-cli/antigravity-oauth-token")
    paths = ENV["LEMANS_ANTIGRAVITY_AUTH_FILE"] ? [File.expand_path(ENV["LEMANS_ANTIGRAVITY_AUTH_FILE"])] : ["#{base}-unified", base]
    paths.find { |path| File.file?(path) } or raise "Missing subscription credential"
  end

  def sandbox(config, image: config.environment.profiles.fetch("fizzy").image, network: config.agent.environment.network)
    raise "Invalid model network" unless network.allowlist? && !network.hosts.include?("*")
    env = Stage2Sandbox.new(image: Lemans::Config::ImageSpec.registry(image), resources: config.environment.resources, network:)
    env.start
    yield env
  ensure
    env&.stop
  end

  def review_sandbox(task)
    network = task.config.agent.environment.network
    raise "Invalid review network" unless network.allowlist? && !network.hosts.include?("*")
    env = Stage2Sandbox.new(image: task.environment_image, resources: task.environment.resources,
      labels: { "lemans.phase" => "agent" }, network: Lemans::Config::NetworkPolicy.new("none"))
    env.start
    Lemans::Trial::Setup.new(task, files: task.setup.files, commands: task.setup.commands, seed: task.seed?).execute!(env)
    yield env, -> { env.switch_network_policy!(network) }
  ensure
    env&.stop
  end

  def run_as_solver(home, command)
    dir = Shellwords.escape(home)
    "chown -R solver:solver #{dir} && exec setpriv --reuid=solver --regid=solver --init-groups --no-new-privs env -u GEMINI_API_KEY -u GOOGLE_API_KEY -u GOOGLE_GENAI_USE_VERTEXAI HOME=#{dir} #{command}"
  end

  # Only fixed descriptions and known window labels may reach a receipt or
  # the terminal. Raw usage output and arbitrary exceptions stay private.
  class QuotaError < RuntimeError; end

  # Apply the same rules to a fresh reading and to a saved interruption
  # at its recorded timestamp. A disabled window has no balance or reset.
  def validate_quota!(windows, at)
    unless windows.is_a?(Array) && windows.size == 2 && windows.all? { |w| w.is_a?(Hash) } &&
        windows.map { |w| w[:label] }.sort == %w[5h weekly]
      raise QuotaError, "Missing or duplicate Gemini quota windows"
    end
    weekly = windows.find { |w| w[:label] == "weekly" }
    windows.each do |w|
      label = w[:label]
      if w.key?(:disabled)
        next if w == { label: "5h", disabled: true } && weekly[:remaining_pct] == 0
        raise QuotaError, "Invalid disabled quota window (#{label})"
      end
      pct = w[:remaining_pct]
      raise QuotaError, "Invalid remaining quota (#{label})" unless pct.is_a?(Integer) && (0..100).cover?(pct)
      reset = w[:reset_at]
      unless reset.is_a?(String) && reset.match?(/(?:Z|[+-]\d\d:\d\d)\z/)
        raise QuotaError, "Invalid quota reset (#{label})"
      end
      raise QuotaError, "Stale quota reset (#{label})" unless Time.iso8601(reset) > at
    end
    windows
  rescue ArgumentError, TypeError
    raise QuotaError, "Invalid quota reading"
  end

  def parse_quota(text)
    limits = {}
    text.each_line do |line|
      bucket, label, value, reset, *extra = line.chomp.split("\t", -1).map(&:strip)
      next unless bucket&.match?(/\bGemini\b/i)
      key = case label
      when /\A(?:five[ -]hour|5[ -]?h(?:our)?) limit remaining\z/i then "5h"
      when /\Aweekly limit remaining\z/i then "weekly"
      end
      next unless key
      raise QuotaError, "Ambiguous Gemini quota (#{key})" if limits.key?(key) || extra.any? { |v| !v.empty? }
      if value == "disabled" && reset.to_s.empty?
        limits[key] = { label: key, disabled: true }
      else
        raise QuotaError, "Invalid remaining quota (#{key})" unless value&.match?(/\A\d{1,3}%\z/) && value.to_i <= 100
        limits[key] = { label: key, remaining_pct: value.to_i, reset_at: reset }
      end
    end
    windows = validate_quota!(limits.values_at("5h", "weekly"), Time.now)
    windows.each { |w| w[:reset_at] = Time.iso8601(w[:reset_at]).utc.iso8601 unless w[:disabled] }
  end

  def quota(config)
    sandbox(config) do |env|
      # Check both access paths without sending data to a blocked destination.
      env.exec!("test ! -d /tests && test $(id -u solver) = 10001")
      blocked = env.exec('curl -sS -o /dev/null --max-time 8 -w "%{http_connect}" https://github.com/ 2>/dev/null')
      raise "Allowlist negative control failed" unless blocked.output.strip == "403"
      home = "/run/quota"
      env.upload(auth_file, "#{home}/.gemini/antigravity-cli/antigravity-oauth-token")
      result = env.exec(run_as_solver(home, "agy usage"), timeout: 45)
      raise QuotaError, "agy usage failed with exit #{Integer(result.exit_code)}" unless result.success?
      parse_quota(result.output)
    end
  end
end
