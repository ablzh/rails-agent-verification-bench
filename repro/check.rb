# frozen_string_literal: true

require "digest"
require "json"
require "open3"
require "yaml"

module Repro
  ROOT = File.expand_path("..", __dir__)
  TAG = "protocol-v1.0-high-02"
  ADDENDUM = "#{TAG}-addendum-01"
  COMMIT = "refs/tags/#{TAG}^{commit}"
  INPUTS = %w[bin lib docker modes Gemfile Gemfile.lock versions.yml].freeze
  module_function

  def git(dir, *args)
    out, status = Open3.capture2("git", "-C", dir, *args)
    raise "Git failed in #{dir}. Fetch the protocol tag and the pinned ai-evals revision." unless status.success?
    out
  end

  def unchanged!(dir, commit, paths)
    changes = git(dir, "diff", "--no-ext-diff", "--name-only", commit, "--", *paths)
    extras = git(dir, "ls-files", "--others", "--", *paths)
    raise "Changed or extra inputs in #{dir}\n#{changes}#{extras}" unless changes.empty? && extras.empty?
  end

  def check_original!
    list = "docs/#{TAG}.sha256"
    sums = git(ROOT, "show", "#{COMMIT}:#{list}")
    message = git(ROOT, "cat-file", "tag", "refs/tags/#{TAG}")
    raise "Unexpected protocol tag" unless message.lines.map(&:strip).include?(Digest::SHA256.hexdigest(sums))
    raise "Changed checksum list" unless File.binread(File.join(ROOT, list)) == sums
    unchanged!(ROOT, COMMIT, %w[docs/protocol-v1.0.md docs/protocol-v1.0.json])
    record = JSON.parse(git(ROOT, "show", "HEAD:docs/#{ADDENDUM}.json"))
    raise "Wrong registration" unless record.fetch("original_commit") == git(ROOT, "rev-parse", COMMIT).strip
    runner = record.fetch("runner_commit")
    raise "Invalid runner revision" unless runner.match?(/\A[a-f0-9]{40}\z/)
    unchanged!(ROOT, runner, INPUTS)
  end

  def check!
    check_original!
    list = "docs/#{ADDENDUM}.sha256"
    sums = git(ROOT, "show", "HEAD:#{list}")
    raise "Changed addendum checksum list" unless File.binread(File.join(ROOT, list)) == sums
    files = sums.lines.map do |line|
      sha, path = line.split
      file = File.join(ROOT, path)
      raise "Changed #{path}" unless !File.symlink?(file) && Digest::SHA256.file(file).hexdigest == sha
      path
    end
    expected = git(ROOT, "ls-tree", "-r", "--name-only", "HEAD").lines(chomp: true) - [list]
    raise "Incomplete checksum list" unless files.sort == expected.sort
    unchanged!(ROOT, "HEAD", INPUTS + files)
    puts "#{TAG} tag and original protocol verified, #{ADDENDUM} verified against #{files.size} checksums"
    YAML.safe_load_file(File.join(ROOT, "versions.yml"))
  end

  def check_upstream!(dir, versions)
    sha = versions.fetch("benchmark").fetch("ai_evals_commit")
    raise "Check out rails/ai-evals at #{sha}" unless git(dir, "rev-parse", "HEAD").strip == sha
    unchanged!(dir, sha, %w[bench.yml docker/fizzy tasks/ft-*])
  end
end

Repro.check! if $PROGRAM_NAME == __FILE__
