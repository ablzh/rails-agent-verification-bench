# frozen_string_literal: true

# Offline checks for the public build path. No Docker, provider or task checkout.
require_relative "../repro/build"
require_relative "../repro/bench"
require_relative "../repro/sorbet"

def rejects(message)
  yield
  raise "Expected failure: #{message}"
rescue RuntimeError => error
  raise unless error.message.start_with?(message)
end

versions = Repro.check!
runtime = versions.fetch("runtime")
registration = CriticRecovery::REGISTRATION
original = "refs/tags/#{registration.fetch("original_tag")}^{}"
raise "Original registration moved" unless Repro.git(Repro::ROOT, "rev-parse", original).strip == registration.fetch("original_commit")
base = JSON.parse(Repro.git(Repro::ROOT, "show", "#{original}:docs/protocol-v1.0.json"))
raise "Inconsistent amendment" unless registration.fetch("tag") == Repro::TAG &&
  registration.fetch("original_series") == base.fetch("series") &&
  registration.fetch("continuation_series").match?(/\A[0-9a-f]{64}\z/) &&
  registration.fetch("continuation_series") != base.fetch("series") &&
  registration.fetch("schedule_sha256") == base.fetch("private_artifact_sha256").fetch("work/schedule.json") &&
  registration.fetch("retry_cell") == CriticRecovery::CELL &&
  registration.fetch("model") == runtime.fetch("model")
%w[protocol-v1.0.md protocol-v1.0.json protocol-v1.0.sha256 protocol-v1.0-addendum-01.md protocol-v1.0-addendum-01.sha256].each do |doc|
  frozen = Repro.git(Repro::ROOT, "show", "#{original}:docs/#{doc}")
  raise "Original protocol changed" unless File.read(File.join(Repro::ROOT, "docs", doc)) == frozen
end
puts "Original protocol, schedule identity and dated critic amendment agree"
raise "Protocol model changed" unless runtime.fetch("model") == "gemini-helium-high" &&
  JSON.parse(File.read(File.join(Repro::ROOT, "docs/protocol-v1.0.json"))).fetch("model") == runtime.fetch("model")
raise "Wrong agy release" unless Repro::AGY_URL.include?("/#{runtime.fetch('agy_cli')}-")
raise "Missing archive digest" unless Repro::AGY_ARCHIVE.match?(/\A[a-f0-9]{64}\z/)

first = { "rule" => "A", "line" => 5 }
second = { "rule" => "B", "line" => 2 }
baseline = Repro.findings("id" => "old", "example" => [first, second, first])
raise "Order affected comparison" unless baseline == Repro.findings("id" => "new", "example" => [first, first, second])
raise "Duplicate lost" if baseline == Repro.findings("example" => [first, second])
raise "Change missed" if baseline == Repro.findings("example" => [first, second, first.merge("line" => 6)])

Dir.mktmpdir("context") do |dir|
  mask = File.umask(0o077)
  begin
    Repro.copy_inputs!(dir)
  ensure
    File.umask(mask)
  end
  paths = Dir.glob("**/*", base: dir).select { |f| File.file?(File.join(dir, f)) }
  raise "Extra build inputs" unless paths.all? { |f| f == "docker/Gemfile.verify" || f.start_with?("modes/checks/", "modes/hooks/") }
  { "docker/Gemfile.verify" => 0o644, "modes/checks/fizzy_shims.rbi" => 0o644,
    "modes/checks/bin_verify" => 0o755, "modes/hooks/pre_tool_use.rb" => 0o755 }.each do |path, mode|
    copy = File.join(dir, path)
    raise "Changed context file" unless FileUtils.compare_file(copy, File.join(Repro::ROOT, path))
    raise "Wrong file mode for #{path}" unless (File.stat(copy).mode & 0o777) == mode
  end
end

fork = "  extend ::ActiveSupport::ForkTracker::CoreExt\n"
%w[base billing].each do |variant|
  eligible = variant == "base" ? %w[connection_pool sqlite3] : %w[ffi httpx sqlite3]
  %w[ffi connection_pool sqlite3 httpx activesupport].each do |gem|
    expected = eligible.include?(gem) ? fork + FrozenSorbet::FORK : fork
    [fork, fork + FrozenSorbet::FORK].each do |source|
      raise "Fork tracker drift" unless FrozenSorbet.declarations(source, gem, variant) == expected
    end
  end
  %w[mission_control-jobs solid_queue].each do |gem|
    owner = variant == "base" ? "mission_control-jobs" : "solid_queue"
    expected = gem == owner ? FrozenSorbet::JOB : FrozenSorbet::EMPTY
    [FrozenSorbet::EMPTY, FrozenSorbet::JOB].each do |source|
      raise "Job mixin drift" unless FrozenSorbet.declarations(source, gem, variant) == expected
    end
  end
end

Dir.mktmpdir("repro") do |dir|
  FileUtils.mkdir_p("#{dir}/docker/fizzy")
  FileUtils.mkdir_p("#{dir}/tasks/ft-saas-billing/environment")
  file = "#{dir}/docker/fizzy/Dockerfile"
  File.write(file, "FROM ruby:3.4.8-slim\nRUN apt-get update -qq && rm -rf /var/cache/apt/archives\n# Chromium needs flags\n")
  File.write("#{dir}/tasks/ft-saas-billing/environment/Dockerfile",
             "FROM other\nRUN apt-get install iproute2\nCOPY saas-environment.patch /tmp/\nENV SAAS=1\n")
  Repro.git(dir, "init", "-q")
  Repro.git(dir, "add", ".")
  Repro.git(dir, "-c", "user.name=test", "-c", "user.email=test@example.org", "commit", "-qm", "fixture")
  pinned = { "benchmark" => { "ai_evals_commit" => Repro.git(dir, "rev-parse", "HEAD").strip } }
  Repro.check_upstream!(dir, pinned)
  rejects("Check out rails/ai-evals") { Repro.check_upstream!(dir, versions) }
  File.write("#{dir}/tasks/ft-saas-billing/extra", "untracked")
  rejects("Changed or extra inputs") { Repro.check_upstream!(dir, pinned) }
  File.delete("#{dir}/tasks/ft-saas-billing/extra")
  File.open(file, "a") { |f| f.puts("# changed") }
  rejects("Changed or extra inputs") { Repro.check_upstream!(dir, pinned) }

  ENV["AGY_ARCHIVE"] = file
  rejects("Wrong agy archive") { Repro.agy!(dir, runtime) }
  raise "Untrusted archive extracted" if File.exist?("#{dir}/agy")
  rejects("Different base Sorbet files") { FrozenSorbet.pin!(dir, "base") }
  %w[0 1].each do |snapshot|
    ENV["REPRO_SNAPSHOT"] = snapshot
    recipe = Repro.dockerfile(dir, runtime)
    raise "Unpinned install" if recipe.include?("install.sh") || recipe.include?("FROM other")
    raise "Missing base pin" unless recipe.include?(Repro::RUBY_IMAGE) && recipe.include?(Repro::PACKAGES)
    raise "Wrong Debian sources" unless recipe.include?("snapshot.debian.org") == (snapshot == "1")
    check = "echo \"#{runtime.fetch('agy_linux_arm64_sha256')}  /root/.local/bin/agy\" | sha256sum -c -"
    raise "Wrong CLI check order" unless recipe.scan(check).size == 2 && recipe.index(check) < recipe.index("agy --version")
    raise "Missing CLI binary" unless recipe.scan("COPY --chmod=0755 agy").size == 2
    raise "Wrong number of stages" unless recipe.lines.grep(/^FROM /).size == 6
    Repro::EXPECTED.each do |name, checks|
      raise "Missing #{name} checks" unless checks.all? { |digest| recipe.include?(digest) }
      raise "Missing runtime stage" unless recipe.include?("FROM verify-#{name} AS runtime-#{name}")
      raise "Unverified types" unless recipe.include?("ruby /tmp/sorbet.rb /app/sorbet #{name}; bundle exec srb tc;")
    end
  end
end

puts "Source integrity, private clone permissions, CLI checks, Sorbet declarations and both recipes passed"
