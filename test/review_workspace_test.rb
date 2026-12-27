# frozen_string_literal: true

# Real task preparation, separate offline containers, no credentials.
require "bundler/setup"
require_relative "../lib/series"

config = Lemans::Config.load_file(ENV.fetch("BENCH", "work/high-02/bench-ready"))
task = config.tasks.find { |t| t.name == "ft-card-reactions" }
CheckEnvironment.offline(task) do |solver|
  solver.exec!("rm -f AGENTS.md saas/AGENTS.md; git add -A; git -c user.name=x -c user.email=x@localhost commit --allow-empty -qm seed")
  before = ReviewWorkspace.tree(solver)
  solver.exec!(<<~'SH')
    set -eu
    mv README.md moved.md
    chmod +x moved.md
    rm -f .gitattributes
    printf 'a\357\243\277x' > unicode.txt
    ln -s moved.md example
    head -c 230000 /dev/urandom > large.bin
    git add -A && git diff --binary --cached > /tmp/control.patch
  SH
  patch = Tempfile.create do |file|
    solver.download("/tmp/control.patch", file.path)
    File.binread(file.path)
  end
  after = ReviewWorkspace.tree(solver)
  raise unless before != after && patch.bytesize > 128_000
  ["base", "payload"].each do |fault|
    CheckEnvironment.offline(task) do |bad|
      if fault == "payload"
        def bad.upload(source, dest)
          super
          exec!("echo incorrect >> /run/first.patch") if dest == "/run/first.patch"
        end
      end
      begin
        ReviewWorkspace.prepare(bad, patch, fault == "base" ? "other" : before, after, {})
        raise "Corrupt review accepted"
      rescue StandardError => e
        raise unless e.message.match?(/base differs|sha256sum|checksum|first\.patch/i)
      end
    end
  end
  CheckEnvironment.offline(task) do |critic|
    report = {}
    ReviewWorkspace.prepare(critic, patch, before, after, report)
    raise unless report["tree_verified"] && report["patch_sha256"] == Digest::SHA256.hexdigest(patch)
    cmd = <<~'SH'
      set -eu
      test "$(git rev-list --count HEAD)" = 1
      git diff --cached --name-only | grep -qx large.bin
      test -x moved.md && test -L example && test -f unicode.txt
      test ! -e /tests && test ! -e /run/verification-base
      for path in app/models/card.rb .git/index test/test_helper.rb config/application.rb db/schema.rb example bin/rails; do
        test -f "$path" && test ! -w "$path" || { echo "Bad permissions $path"; exit 1; }
      done
      test ! -w /usr/local/bundle
      ! touch .git/probe 2>/dev/null
      ! echo data >> example 2>/dev/null
      printf 'puts 1' >/tmp/check.rb
      ruby /tmp/check.rb
      bin/rails runner -e test 'abort unless ActiveRecord::Base.connection.tables.any?'
      bin/rails test > /tmp/suite.log 2>&1 || test "$?" = 1
      grep -E '[0-9]+ runs, [0-9]+ assertions' /tmp/suite.log | tail -1
    SH
    result = critic.exec(Provider.run_as_solver("/home/solver", "bash -eo pipefail -c #{Shellwords.escape(cmd)}"), timeout: 300)
    raise result.output[0, 1200] + critic.exec("head -14 /tmp/suite.log").output unless result.success?
    raise unless after == ReviewWorkspace.tree(critic) && after == ReviewWorkspace.tree(solver)
    puts "Verified read-only review, local diff, visible suite and independent solver"
  end
end
