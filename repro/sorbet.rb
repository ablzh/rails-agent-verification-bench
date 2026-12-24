# frozen_string_literal: true

require "digest"

# Tapioca workers can attribute these shared extensions to different gems.
# Reproduce the declarations in the two protocol images exactly, then check
# every byte of the reusable tree. Task-specific DSL files are generated later.
module FrozenSorbet
  TREES = {
    "base" => "235d02b9d00f656330f42220aadea3518c50c7738899e9c61136f401c69e9c7d",
    "billing" => "857ccc78ddb31c5a94177d27b6677f18c8c6754f33977551fff9193853faee68"
  }.freeze
  FORK = "  extend ::Bundler::ConnectionPool::ForkTracker\n"
  JOB = "module ActiveJob\n  extend ::ActiveJob::EnqueueAfterTransactionCommit::ActiveJobMethods\nend"
  EMPTY = "module ActiveJob; end"
  module_function

  def declarations(text, gem, variant)
    billing = variant == "billing"
    pool = billing ? %w[ffi httpx sqlite3] : %w[connection_pool sqlite3]
    job = billing ? "solid_queue" : "mission_control-jobs"
    if %w[activesupport connection_pool ffi httpx sqlite3].include?(gem)
      anchor = "  extend ::ActiveSupport::ForkTracker::CoreExt\n"
      text.sub(anchor + FORK, anchor).sub(anchor, pool.include?(gem) ? anchor + FORK : anchor)
    elsif %w[mission_control-jobs solid_queue].include?(gem)
      text.sub(JOB, EMPTY).sub(EMPTY, gem == job ? JOB : EMPTY)
    else
      text
    end
  end

  def pin!(root, variant)
    expected = TREES.fetch(variant)
    Dir.chdir(root) do
      Dir.glob("rbi/gems/*.rbi").each do |path|
        original = File.binread(path)
        pinned = declarations(original, File.basename(path).split("@").first, variant)
        File.binwrite(path, pinned) unless pinned == original
      end
      tree = Digest::SHA256.new
      Dir.glob("./**/*", File::FNM_DOTMATCH).sort.each do |path|
        next if path.start_with?("./rbi/dsl/") || !File.file?(path)
        tree << "#{Digest::SHA256.file(path).hexdigest}  #{path}\n"
      end
      raise "Different #{variant} Sorbet files: #{tree.hexdigest}" unless tree.hexdigest == expected
      puts "Verified #{variant} Sorbet files #{expected}"
    end
  end
end

FrozenSorbet.pin!(*ARGV) if $PROGRAM_NAME == __FILE__
