# frozen_string_literal: true

require_relative "sandbox"
require "shellwords"
require "time"

module Provider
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

  def run_as_solver(home, command)
    dir = Shellwords.escape(home)
    "chown -R solver:solver #{dir} && exec setpriv --reuid=solver --regid=solver --init-groups --no-new-privs env HOME=#{dir} #{command}"
  end

  def parse_quota(text)
    limits = text.lines.filter_map do |line|
      bucket, label, value, reset = line.chomp.split("\t")
      next unless bucket&.match?(/Gemini/i) && value&.match?(/\d+/)
      pct = Integer(value[/\d+/])
      raise "Invalid remaining quota" unless pct.between?(0, 100)
      { label: label.strip, remaining_pct: pct, reset_at: reset.to_s.strip }
    end
    raise "Missing required Gemini quota windows" unless [/week/i, /five hour|5.?h/i].all? { |r| limits.any? { |l| l[:label].match?(r) } }
    limits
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
