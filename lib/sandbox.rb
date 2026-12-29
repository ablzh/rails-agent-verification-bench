# frozen_string_literal: true

require "lemans"
require "securerandom"
require "shellwords"

# Keep the pinned Lemans lifecycle and proxy. Setup never has public egress.
# An internal network is needed before the proxy can be attached.
class Stage2Sandbox < Lemans::Environments::Docker
  # Lemans truncates fractional seconds. In GNU timeout a zero disables
  # enforcement, so keep the exact positive deadline inside a rounded guard.
  def exec(command, timeout: nil, timer: nil, **opts)
    if timer || (timeout && timeout != timeout.to_i)
      raise ArgumentError, "Nonpositive timeout" unless timeout.positive?
      seconds = format("%.9f", [timeout, 0.000000001].max)
      if timer
        # Only GNU timeout writes here. Restore merged CLI output before
        # dropping privileges. The one-use file dies with the sandbox.
        notice = "/run/lemans-deadline-#{SecureRandom.hex(16)}"
        child = Shellwords.escape("exec 2>&1\n#{command}")
        command = "exec timeout --verbose #{seconds} bash -c #{child} 2>#{notice}"
      else
        command = "exec timeout #{seconds} bash -c #{Shellwords.escape(command)}"
      end
      timeout = timeout.ceil + 1
    end
    result = super(command, timeout:, **opts)
    if timer && result.exit_code == 124
      timer[:fired] = super("test -s #{notice}", timeout: 5).success?
    end
    result
  end

  def switch_network_policy!(policy)
    raise Lemans::ConfigError, "public network forbidden" if policy.public?
    return if network.to_h == policy.to_h

    super
  end

  private

  def run_args
    raise Lemans::ConfigError, "public network forbidden" if network.public?
    net = "none"
    if network.allowlist? || labels["lemans.phase"] == "agent"
      create_internal_network!
      net = internal_network
    end
    ["--detach", "--init", "--pull", "never", "--name", @name, "--network", net,
     "--cpus", resources.cpus.to_s, "--memory", "#{resources.memory}m",
     "--env", "SE_OFFLINE=true", "--env", "SE_AVOID_STATS=true",
     "--security-opt", "no-new-privileges", *label_args, "--entrypoint", "sh",
     image.name, "-c", "tail -f /dev/null"]
  end
end

Lemans::Environments.register("docker", Stage2Sandbox)
