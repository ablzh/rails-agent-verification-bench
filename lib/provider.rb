# frozen_string_literal: true

require_relative "sandbox"
require "shellwords"
require "time"

module Provider
  # Match the rejection itself, including Lemans and reviewer envelopes.
  # A percentage, a quoted example or a generic HTTP 429 is insufficient.
  QUOTA_NAME = /(?:(?:your|the) )?(?:(?:individual|model|weekly) )?quota(?: limit)?/i
  QUOTA_REJECTION = /
    \A\s*(?:critic\s+unavailable:\s*)?
    (?:antigravity:\s+no\s+successful\s+result\s+\(exit\s+\d+\):\s*)?(?:error:\s*)?
    (?:
      #{QUOTA_NAME}\s+(?:has\s+been\s+|is\s+)?(?:exceeded|exhausted|depleted|reached)
      | (?:you(?:\s+have|'ve)?\s+)?(?:exceeded|exhausted|reached)\s+#{QUOTA_NAME}
      | quota_exceeded
    )
    (?=\s*\z|[.!](?:\s|\z)|\s+for\s+(?:this\s+)?(?:model|gemini)\b|\s+at\s+(?:solver|critic|revision)\s+timeout\z)
  /ix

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

  def parse_quota(text)
    limits = {}
    text.each_line do |line|
      bucket, label, value, reset = line.chomp.split("\t").map(&:strip)
      next unless bucket&.match?(/\bGemini\b/i)
      key = case label
      when /\A(?:five[ -]hour|5[ -]?h(?:our)?) limit remaining\z/i then "5h"
      when /\Aweekly limit remaining\z/i then "weekly"
      end
      next unless key
      raise "Invalid remaining quota" unless value&.match?(/\A\d{1,3}%\z/) && value.to_i <= 100
      raise "Ambiguous Gemini quota" if limits.key?(key)
      raise "Invalid quota reset" unless reset&.match?(/(?:Z|[+-]\d\d:\d\d)\z/)
      at = Time.iso8601(reset)
      raise "Stale quota reset" unless at > Time.now
      limits[key] = { label: key, remaining_pct: value.to_i, reset_at: at.utc.iso8601 }
    end
    raise "Missing required Gemini quota windows" unless limits.size == 2
    limits.values_at("5h", "weekly")
  rescue ArgumentError
    raise "Invalid quota reset"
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
      raise "agy usage failed with exit #{result.exit_code}" unless result.success?
      parse_quota(result.output)
    end
  end
end
