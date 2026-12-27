# frozen_string_literal: true

require_relative "check"
require "fileutils"
require "json"
require "tmpdir"

module Repro
  AGY_URL = "https://storage.googleapis.com/antigravity-public/antigravity-cli/1.6.4-4620199824064512/linux-arm/cli_linux_arm64.tar.gz"
  AGY_ARCHIVE = "eeade1b2b4f13bb950c1eceea202ba3ed3476ddc09a356ee442c711293361564"
  RUBY_IMAGE = "docker.io/library/ruby:3.4.8-slim@sha256:5f6baf2a631d606ed3525bfa3ddc694277e08385e31bbfecac35de930305d4cc"
  PACKAGES = "21e5879ea47d8819700bfeaf4a7c8dc268ad00ff7460f79eef7c657a6b0095f0"

  # These are the additional versions installed alongside the locked Fizzy bundle.
  VERIFY_GEMS = %w[activemodel:8.1.4.1 activerecord:8.1.4.1 activesupport:8.1.4.1
                   herb:0.11.1 netrc:0.11.0 rbi:0.5.0 require-hooks:0.5.1
                   rubydex:0.4.4 spoom:1.8.14].freeze
  I18N_GEMS = %w[actionpack:8.1.4.1 actionview:8.1.4.1 loofah:2.25.3 nokogiri:1.19.7
                 rails-html-sanitizer:1.7.2 railties:8.1.4.1 useragent:0.16.11].freeze
  # Git tree, verification lock and complete installed gem inventory in protocol images.
  EXPECTED = {
    "base" => %w[a8ce1dac18b64187b1d5bce40496f267fcaa7594
                 2a11ca75e8e3f9b670a4096b05e18512e28965cd8717a46889d4526e51649ae3
                 348919c9ee98075734ba00c8e7ad1aeab2eddfe2b91d259d3099868e14aaa751],
    "billing" => %w[b49d61dc6fb13e0139cfca52515205681563ccf9
                    244f5a900a2bbabd7c9c52e65ab8cd82019ad7e47a58bddb4af94051ae31f08b
                    4e6a58af2cc1fb744bb62df9dc94679107d2e9798798079bc677e3fcf4a4e3dd]
  }.freeze
  module_function

  def agy!(context, runtime)
    Dir.mktmpdir("agy-") do |dir|
      archive = ENV["AGY_ARCHIVE"] || File.join(dir, "agy.tar.gz")
      unless ENV["AGY_ARCHIVE"]
        system("curl", "--proto", "=https", "--proto-redir", "=https", "-fsSL",
               "--connect-timeout", "20", "--max-time", "300", "--retry", "5",
               "-o", archive, AGY_URL, exception: true)
      end
      raise "Wrong agy archive SHA-512" unless Digest::SHA512.file(archive).hexdigest == runtime.fetch("agy_linux_arm64_archive_sha512")
      raise "Wrong agy archive SHA-256" unless Digest::SHA256.file(archive).hexdigest == AGY_ARCHIVE &&
        AGY_ARCHIVE == runtime.fetch("agy_linux_arm64_archive_sha256")
      file = File.join(context, "agy")
      system("tar", "-xzOf", File.expand_path(archive), "antigravity", out: file, exception: true)
      raise "Wrong agy binary SHA-256" unless Digest::SHA256.file(file).hexdigest == runtime.fetch("agy_linux_arm64_sha256")
      puts "Verified agy #{runtime.fetch('agy_cli')} archive and Linux ARM64 binary"
    end
  end

  # A private clone can have umask 077. Use the tagged blobs and Git modes for
  # the build inputs so Bundler can read Gemfile when a mode opens /opt/verify.
  def copy_inputs!(dir)
    files = git(ROOT, "ls-tree", "-r", COMMIT, "--", "docker/Gemfile.verify",
                "modes/checks/fizzy_shims.rbi", "modes/checks/tapioca_postrequire.rb")
    files.each_line do |line|
      entry, path = line.chomp.split("\t", 2)
      mode, type, sha = entry.split
      raise "Unexpected build input" unless type == "blob" && %w[100644 100755].include?(mode)
      target = File.join(dir, path)
      FileUtils.mkdir_p(File.dirname(target))
      File.binwrite(target, git(ROOT, "cat-file", "blob", sha))
      File.chmod(mode.to_i(8) & 0o777, target)
    end
  end

  # Never send work/, host credentials, ticket text, solutions or tests.
  def dockerfile(upstream, runtime)
    app = File.read(File.join(upstream, "docker/fizzy/Dockerfile"))
    # Use the bundled BuildKit frontend. A floating dockerfile:1 would
    # contact the registry before the first pinned stage is even resolved.
    app.sub!(/\A# syntax=.*\n/, "")
    app.sub!(/^FROM .*$/, "FROM #{RUBY_IMAGE} AS app")
    app["RUN apt-get update -qq"] = <<~'SH'.strip if ENV["REPRO_SNAPSHOT"] == "1"
      RUN cp /etc/apt/sources.list.d/debian.sources /tmp/original.sources && \
          sed -i -E 's@^URIs: http://deb.debian.org/([^ ]+)$@URIs: https://snapshot.debian.org/archive/\1/20261221T020000Z/@' /etc/apt/sources.list.d/debian.sources && \
          apt-get -o Acquire::Check-Valid-Until=false -o Acquire::Retries=4 update -qq
    SH
    app.sub!("/var/cache/apt/archives", "/var/cache/apt/archives && mv /tmp/original.sources /etc/apt/sources.list.d/debian.sources") if ENV["REPRO_SNAPSHOT"] == "1"
    app["# Chromium needs"] = <<~SH.strip
      RUN dpkg-query -W | sha256sum | grep -q '^#{PACKAGES} ' || { echo 'Debian packages changed. Try REPRO_SNAPSHOT=1.'; exit 1; }
      # Chromium needs
    SH
    billing = File.read(File.join(upstream, "tasks/ft-saas-billing/environment/Dockerfile"))
    # The ARM64 app already contains iproute2, as in the frozen build directions.
    billing = "FROM app AS saas\n" + billing[billing.index("COPY saas-environment.patch")..]
    verify = File.read(File.join(ROOT, "docker/Dockerfile.verify")).split(/^FROM .*\n/, 2).fetch(1)
    # Copy the already verified release into the private build context.
    verify[/^# Pre-bake.*?(?=^RUN test .*agy --version)/m] = <<~DOCKER
      COPY --chmod=0755 agy /root/.local/bin/agy
      RUN echo "#{runtime.fetch('agy_linux_arm64_sha256')}  /root/.local/bin/agy" | sha256sum -c - && ln -s /root/.local/bin/agy /usr/local/bin/agy
    DOCKER
    verify.sub!("gem install --no-document", "gem install --no-document --ignore-dependencies #{VERIFY_GEMS.join(' ')}")
    verify["RUN set -eu;"] = "RUN --mount=type=bind,source=sorbet.rb,target=/tmp/sorbet.rb set -eu;"
    final = File.read(File.join(ROOT, "docker/Dockerfile.runtime")).split(/^FROM .*\n/, 2).fetch(1)
    final.sub!("gem install --no-document rails-i18n -v 8.1.0",
               "gem install --no-document --ignore-dependencies rails-i18n:8.1.0 #{I18N_GEMS.join(' ')}")
    stages = EXPECTED.map do |name, (tree, lock, gems)|
      source = name == "billing" ? "saas" : "app"
      checked = verify.sub("bundle exec srb tc;", "ruby /tmp/sorbet.rb /app/sorbet #{name}; bundle exec srb tc;")
      <<~DOCKER
        FROM #{source} AS verify-#{name}
        #{checked}
        FROM verify-#{name} AS runtime-#{name}
        #{final}
        RUN test "$(stat -c %a /opt/verify)" = 700 && \\
            test "$(stat -c %a /opt/verify/Gemfile)" = 644 && \\
            test "$(git rev-parse HEAD^{tree})" = "#{tree}" && \\
            echo "#{lock}  /opt/verify/Gemfile.lock" | sha256sum -c - && \\
            ruby -e 'puts Gem::Specification.map { |s| s.name + ":" + s.version.to_s }.sort.uniq' | sha256sum | grep '^#{gems} '
      DOCKER
    end
    [app, billing, *stages].join("\n")
  end

  def build!(upstream, prefix)
    versions = check!
    check_upstream!(upstream, versions)
    runtime = versions.fetch("runtime")
    raise "Use a local lowercase image prefix" unless prefix.match?(/\A[a-z0-9]+(?:-[a-z0-9]+)*\z/)
    arch = IO.popen(%w[docker version --format {{.Server.Os}}/{{.Server.Arch}}], &:read).strip
    raise "A Linux ARM64 Docker engine is required" unless arch == "linux/arm64"
    targets = EXPECTED.keys.to_h do |variant|
      image = "#{prefix}-#{variant}:v1"
      raise "Already exists: #{image}. Use a fresh prefix." if system("docker", "image", "inspect", image, out: File::NULL, err: File::NULL)
      args = { "BASE_GEMFILE" => variant == "billing" ? "Gemfile.saas" : "Gemfile",
               "SORBET_INCLUDE_SAAS" => (variant == "billing").to_s,
               "AGY_SHA256" => runtime.fetch("agy_linux_arm64_sha256"), "AGY_VERSION" => runtime.fetch("agy_cli") }
      [variant, { target: "runtime-#{variant}", tags: [image], platforms: ["linux/arm64"], args: args }]
    end
    Dir.mktmpdir("fizzy-build-") do |dir|
      agy!(dir, runtime)
      copy_inputs!(dir)
      FileUtils.cp("#{__dir__}/sorbet.rb", dir)
      FileUtils.cp("#{upstream}/tasks/ft-saas-billing/environment/saas-environment.patch", dir)
      File.write("#{dir}/Dockerfile", dockerfile(upstream, runtime))
      File.write("#{dir}/docker-bake.json", JSON.generate(target: targets))
      system("docker", "buildx", "bake", "--no-cache", "--pull", "--load", "--progress=plain",
             *targets.keys, chdir: dir, exception: true)
    end
    targets.each_value { |target| puts "Built #{target.fetch(:tags).first}" }
  end
end

if $PROGRAM_NAME == __FILE__
  STDOUT.sync = true
  abort "Usage: ruby repro/build.rb [ai-evals checkout] [image prefix]" if ARGV.size > 2
  Repro.build!(File.expand_path(ARGV.fetch(0, "../ai-evals")), ARGV.fetch(1, "fizzy-high-02"))
end
