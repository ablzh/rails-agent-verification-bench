# frozen_string_literal: true

require "digest"
require "open3"
require "yaml"

module Repro
  ROOT = File.expand_path("..", __dir__)
  TAG = "protocol-v1.0"
  COMMIT = "b04d33b17c5bcc27658e6a6ddbebed23af825a4d"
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

  def check!
    raise "Unexpected protocol tag" unless git(ROOT, "rev-parse", "#{TAG}^{commit}").strip == COMMIT
    list = "docs/protocol-v1.0.sha256"
    sums = git(ROOT, "show", "#{COMMIT}:#{list}")
    raise "Changed checksum list" unless File.binread(File.join(ROOT, list)) == sums
    sums.each_line do |line|
      sha, path = line.split
      original = git(ROOT, "show", "#{COMMIT}:#{path}")
      raise "Invalid tagged #{path}" unless Digest::SHA256.hexdigest(original) == sha
      # The live README contains installation instructions added after the freeze.
      next if path == "README.md"
      raise "Changed #{path}" unless Digest::SHA256.file(File.join(ROOT, path)).hexdigest == sha
    end
    unchanged!(ROOT, COMMIT, INPUTS)
    puts "#{TAG}: #{sums.lines.size} tagged checksums OK, series sources unchanged"
    YAML.safe_load_file(File.join(ROOT, "versions.yml"))
  end

  def check_upstream!(dir, versions)
    sha = versions.fetch("benchmark").fetch("ai_evals_commit")
    raise "Check out rails/ai-evals at #{sha}" unless git(dir, "rev-parse", "HEAD").strip == sha
    unchanged!(dir, sha, %w[bench.yml docker/fizzy tasks/ft-*])
  end
end

Repro.check! if $PROGRAM_NAME == __FILE__
