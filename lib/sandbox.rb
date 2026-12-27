# frozen_string_literal: true

require "lemans"
require "shellwords"

# Keep the pinned Lemans lifecycle and proxy. Setup never has public egress.
# An internal network is needed before the proxy can be attached.
class Stage2Sandbox < Lemans::Environments::Docker
  # Lemans truncates fractional seconds. In GNU timeout a zero disables
  # enforcement, so keep the exact positive deadline inside a rounded guard.
  def exec(command, timeout: nil, **opts)
    if timeout && timeout != timeout.to_i
      raise ArgumentError, "Nonpositive timeout" unless timeout.positive?
      seconds = format("%.9f", [timeout, 0.000000001].max)
      command = "exec timeout #{seconds} bash -c #{Shellwords.escape(command)}"
      timeout = timeout.ceil + 1
    end
    super(command, timeout:, **opts)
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
