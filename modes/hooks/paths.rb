# frozen_string_literal: true

require_relative "../checks/recorder"
require "digest"

module HookPaths
  DIR = ENV.fetch("HOOK_LOG_DIR", "/run/verify-hooks")
  QUEUE = ENV.fetch("HOOK_QUEUE_DIR", File.file?("/run/verification-base") ? "/run/verify-queue" : DIR)
  COVERED = %r{\A(?:(?:saas/)?app/(?:models|controllers|jobs|mailers|helpers|channels|views)/.*|(?:saas/)?db/migrate/.*|lib/.*|config/routes)\.rb\z}

  def self.files(root)
    paths, _, status = Open3.capture3("git", "ls-files", "-co", "--exclude-standard", "-z", chdir: root)
    raise "Cannot enumerate workspace" unless status.success?
    paths.split("\0").grep(COVERED).filter_map do |path|
      f = File.join(root, path)
      [path, Digest::SHA256.file(f).hexdigest] if File.file?(f) && !File.symlink?(f)
    end.to_h
  end

  def self.before_path(payload)
    File.join(QUEUE, "shell-#{Integer(payload.fetch("stepIdx", 0))}.json")
  end
end
