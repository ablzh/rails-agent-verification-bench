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
record = "docs/protocol-v1.0.json"
manifest = JSON.parse(File.read(File.join(Repro::ROOT, record)))
raise "Stale registration" unless manifest.fetch("tag") == Repro::TAG &&
  manifest.fetch("status") == "registered" && manifest.dig("pilot", "verified_cells") == 6 &&
  manifest.dig("pilot", "included_in_main") == false &&
  manifest.fetch("runtime") == runtime && manifest.fetch("checkers") == versions.fetch("checkers") &&
  manifest.fetch("normalized_bench_sha256") == "fa1017733efa36d970dba8adf257ecd05ffb2dd17fe5072786e97dd78ce3c018" &&
  QuotaContinuation.registration.fetch("normalized_bench_sha256").match?(/\A[a-f0-9]{64}\z/) &&
  manifest.fetch("agy_cli") == runtime.fetch("agy_cli")
raise "Wrong trial design" unless manifest.fetch("scheduled_cells") == 360 &&
  manifest.fetch("completed_cells_at_freeze").zero? && manifest.fetch("shared_budget_minutes") == 90 &&
  manifest.fetch("phase_reservations") == false && !manifest.key?("mode6_handoff_minutes")
list = "docs/#{Repro::TAG}.sha256"
sources = File.readlines(File.join(Repro::ROOT, list), chomp: true).to_h do |line|
  hash, path = line.split("  ", 2)
  [path, hash]
end
raise "Inconsistent source manifest" unless manifest.fetch("source_sha256") == sources.except(record)
changed = Repro.git(Repro::ROOT, "diff", "--name-only", manifest.fetch("source_revision"), Repro::COMMIT).lines(chomp: true)
raise "Registration changed the candidate" unless changed.sort == [list, record].sort
archived = JSON.parse(Repro.git(Repro::ROOT, "show", "protocol-v1.0-addendum-02:docs/protocol-v1.0-addendum-02.json"))
raise "Original registration moved" unless Repro.git(Repro::ROOT, "rev-parse", "protocol-v1.0^{}").strip == archived.fetch("original_commit")
raise "Archive digest not pinned" unless runtime.fetch("agy_linux_arm64_archive_sha256") == Repro::AGY_ARCHIVE &&
  runtime.fetch("agy_linux_arm64_archive_sha512").match?(/\A[a-f0-9]{128}\z/)
raise "Protocol model changed" unless runtime.fetch("model") == "gemini-helium-high" &&
  manifest.fetch("model") == runtime.fetch("model")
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
    "modes/checks/tapioca_postrequire.rb" => 0o644 }.each do |path, mode|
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
