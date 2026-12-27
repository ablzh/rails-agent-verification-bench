# frozen_string_literal: true

require "shellwords"
require "tempfile"
require "digest"

# Compare the *actual* solution files independently of the Git diff. Neither
# absolute paths, timestamps nor the solver's instructions belong to the patch.
module ReviewWorkspace
  module_function

  MANIFEST = <<~'RUBY'
    require "digest"
    require "open3"
    out, status = Open3.capture2("git", "ls-files", "-co", "--exclude-standard", "-z")
    abort unless status.success?
    digest = Digest::SHA256.new
    out.b.split("\0").uniq.sort.each do |path|
      next if %w[AGENTS.md saas/AGENTS.md].include?(path)
      next unless File.symlink?(path) || File.file?(path)
      mode = File.symlink?(path) ? "link" : (File.executable?(path) ? "x" : "file")
      hash = mode == "link" ? Digest::SHA256.hexdigest(File.readlink(path)) : Digest::SHA256.file(path).hexdigest
      digest << path << "\0" << mode << hash
    end
    puts digest.hexdigest
  RUBY

  def tree(env)
    cmd = "setpriv --reuid=solver --regid=solver --init-groups env HOME=/home/solver ruby -e #{Shellwords.escape(MANIFEST)}"
    hash = env.exec!(cmd).output.strip
    raise "Invalid project manifest" unless hash.match?(/\A[a-f0-9]{64}\z/)
    hash
  end

  def prepare(env, patch, base, expected, report)
    env.exec!(<<~SH)
      set -eu
      test ! -e /tests
      rm -rf .git AGENTS.md saas/AGENTS.md
      git init -q && git add -A
      git -c user.name=fixture -c user.email=fixture@localhost commit -qm "Task baseline"
      chmod -R a+rX /app
    SH
    report["base_sha256"] = tree(env)
    raise "Review base differs from solver" unless report["base_sha256"] == base
    report["patch_sha256"] = sha = Digest::SHA256.hexdigest(patch)
    Tempfile.create("review") do |file|
      file.binmode
      file.write(patch)
      file.flush
      env.upload(file.path, "/run/first.patch")
    end
    env.exec!(<<~SH)
      set -eu
      echo '#{sha}  /run/first.patch' | sha256sum -c -
      git update-index --refresh
      git apply --index --binary --whitespace=nowarn /run/first.patch
      rm -f /run/first.patch
      test "$(git rev-list --count HEAD)" = 1
      test ! -L test
      mkdir -p test/vcr_cassettes
      chown -Rh root:root /app
      chmod -R a+rX,a-w /app
      # Sticky runtime directories allow new files but keep tracked files
      # and the original tree protected. No solver directory is mounted.
      for d in tmp storage log; do
        test ! -L "$d"
        mkdir -p "$d"
        find "$d" -type d -exec chmod 1777 {} +
      done
      git ls-files -z --others --ignored --exclude-standard -- tmp log storage |
        xargs -0 -r chown -h solver:solver
      find tmp log storage -user solver -type f -exec chmod u+w {} +
      find /usr/local/bundle ! -type l -perm /022 -exec chmod go-w {} +
    SH
    report["tree_sha256"] = tree(env)
    raise "Review project differs from solver" unless report["tree_sha256"] == expected
    report["tree_verified"] = true
  end
end
