# frozen_string_literal: true

require "lemans"

# Keep the pinned Lemans lifecycle and proxy. Setup never has public egress.
# An internal network is needed before the proxy can be attached.
class Stage2Sandbox < Lemans::Environments::Docker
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
