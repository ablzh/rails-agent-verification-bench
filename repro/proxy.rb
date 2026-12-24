# frozen_string_literal: true

require_relative "check"
require "json"
require "lemans"

module Repro
  # Lemans names this helper by a digest of its Dockerfile and source files.
  # Resolve its moving ruby:3.4-alpine reference to the original base layers.
  PROXY_BASE = "ruby:3.4-alpine@sha256:9dcabcff41be1383e226da7504827406e535d3b694763881608240759dc68cdc"
  PROXY_LAYERS = "8ea302c700c86ce6d1b1011f8546ec2d224b038899c98b5afb1507cefb2ed226"
  SERVER = "1d09eb01073df78b333b263abb4cd24f6a77e20106ea8b012e8b32bdbd196a16"
  module_function

  def proxy!(name: nil)
    check!
    spec = Lemans::Environments::Docker.proxy_image
    name ||= spec.name
    raise "Changed Lemans proxy" unless Digest::SHA256.file(spec.context_dir.join("server.rb")).hexdigest == SERVER
    listed, status = Open3.capture2("docker", "image", "ls", "-q", "#{name}:latest")
    raise "Cannot list Docker images" unless status.success?
    if listed.empty?
      recipe = spec.dockerfile_path.read
      recipe["FROM ruby:3.4-alpine"] = "FROM #{PROXY_BASE}"
      recipe["COPY server.rb"] = "COPY --chmod=0644 server.rb"
      IO.popen(%W[docker buildx build --pull --no-cache --load --platform linux/arm64
                  --tag #{name} --file - #{spec.context_dir}], "w") { |io| io.write(recipe) }
      raise "Proxy build failed" unless $?.success?
    end
    output, status = Open3.capture2("docker", "image", "inspect", name)
    raise "Proxy image missing" unless status.success?
    image = JSON.parse(output).fetch(0)
    layers = image.dig("RootFS", "Layers")
    raise "Unexpected proxy base or entrypoint" unless layers.size == 5 &&
      Digest::SHA256.hexdigest(layers.take(4).join) == PROXY_LAYERS &&
      image.dig("Config", "Entrypoint") == ["ruby", "/server.rb"]
    sha, status = Open3.capture2("docker", "run", "--rm", "--network", "none", "--read-only",
                                "--entrypoint", "sha256sum", image.fetch("Id"), "/server.rb")
    raise "Wrong proxy server" unless status.success? && sha.split.first == SERVER
    puts "Verified Lemans proxy #{name}"
  end
end

Repro.proxy! if $PROGRAM_NAME == __FILE__
