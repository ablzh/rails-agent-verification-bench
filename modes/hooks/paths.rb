# frozen_string_literal: true

require_relative "../checks/recorder"
require_relative "../checks/database_state"
require_relative "../checks/feedback"
require "time"
require "securerandom"

module HookPaths
  LIVE = File.file?("/run/verification-base")
  DIR = LIVE ? "/run/verify-hooks" : ENV.fetch("HOOK_LOG_DIR", "/run/verify-hooks")
  # This directory is created once per fresh attempt. No other trial shares it.
  QUEUE = LIVE ? "/run/verify-queue" : ENV.fetch("HOOK_QUEUE_DIR", DIR)
  FULL = %w[database_consistency archspec rubocop_rails brakeman].freeze
  module_function

  def root(payload) = LIVE ? "/app" : File.expand_path(payload["cwd"] || Dir.pwd)

  def select_tools(paths)
    selected = []
    paths.each do |path|
      next if path.match?(%r{\.(?:md|rdoc|png|jpg|jpeg|gif|ico|webp|css)\z}i)
      if path.end_with?(".erb")
        selected << "brakeman"
        next
      end
      ruby = path.match?(%r{(?:\.rb|\.rake|\.gemspec|/Gemfile|/Rakefile|\AGemfile|\ARakefile)\z})
      excluded = path.match?(%r{\A(?:db/schema[^/]*\.rb|saas/db/saas_schema[^/]*\.rb|(?:sorbet|vendor|tmp|node_modules)/)})
      selected << "rubocop_rails" if ruby && !excluded
      next if ruby && path.match?(%r{\A(?:saas/)?test/})
      selected.concat(%w[archspec brakeman database_consistency])
      selected << "rubocop_rails" unless ruby || path.match?(%r{\.(?:js|ts|yml|yaml|json|lock)\z})
    end
    FULL & selected
  end

  def files(root)
    out, _, status = Open3.capture3("git", "ls-files", "-co", "--exclude-standard", "-z", chdir: root)
    raise "Cannot enumerate workspace" unless status.success?
    out.split("\0").uniq.sort.filter_map do |path|
      next if path == "bin/verify"
      name = File.join(root, path)
      if File.symlink?(name)
        [path, "link:#{File.readlink(name)}"]
      elsif File.file?(name)
        [path, "#{File.stat(name).mode}:#{Digest::SHA256.file(name).hexdigest}"]
      end
    end.to_h
  end

  def key(*values) = Digest::SHA256.hexdigest(JSON.generate(values))
  def changed(before, after) = (before.keys | after.keys).reject { |p| before[p] == after[p] }
  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # The pinned CLI runs with an explicit config and bundle, no RuboCop cache.
  # Include project configuration, Rails schema and dependencies even for
  # file lint. Only a bounded, regular-file invocation gets a narrower key.
  def lint_scope(paths, tree)
    return unless paths.all? { |p| p.end_with?(".rb") }
    files = paths.select { |p| tree[p] && !tree[p].start_with?("link:") }
    files unless files.empty?
  end

  def lint_inputs(tree, scope)
    root = LIVE ? "/opt/verify" : ENV.fetch("VERIFY_ROOT", "/opt/verify")
    inputs = %w[Gemfile Gemfile.lock baseline.json checks/rubocop_behavioral.yml checks/findings.rb].to_h do |file|
      path = File.join(root, file)
      [file, (Digest::SHA256.file(path).hexdigest if File.file?(path))]
    end
    dependencies = tree.select do |p, _|
      p.match?(%r{(?:\A|/)(?:\.rubocop[^/]*|\.ruby-version|\.bundle/config|Gemfile[^/]*|gems\.rb|gems\.locked|[^/]+\.gemspec|db/[^/]*schema[^/]*\.rb|config/.*|lib/rubocop/.*)\z})
    end
    # db/schema.rb can be ignored by Git but consulted by rubocop-rails.
    schema = Digest::SHA256.file("db/schema.rb").hexdigest if File.file?("db/schema.rb")
    key(scope.map { |p| [p, tree[p]] }, inputs, dependencies, schema)
  end

  def input_versions(tree, state, tools, scope)
    project = key(tree, state)
    tools.to_h do |name|
      version = if name == "rubocop_rails"
        key(name, lint_inputs(tree, scope || []), scope || project)
      else
        project
      end
      [name, version]
    end
  end

  def context(payload)
    tool = payload["toolCall"] || {}
    { "author" => payload["conversationId"], "root" => payload["rootConversationId"],
      "step" => payload["stepIdx"], "call" => tool["id"], "tool" => tool["name"] }
  end

  def before_path(payload)
    ctx = context(payload)
    File.join(QUEUE, "before-#{key(ctx["root"], ctx["author"], ctx["call"] || [ctx["step"], payload["toolCall"]])}.json")
  end

  def locked
    FileUtils.mkdir_p(QUEUE)
    File.open("#{QUEUE}/lock", "a") do |file|
      file.flock(File::LOCK_EX)
      yield
    end
  end

  def write(name, data)
    temp = "#{name}.#{SecureRandom.hex(6)}"
    File.open(temp, "wx") { |f| f.write(JSON.generate(data)) }
    File.rename(temp, name)
  end

  def emit(event, data = {}, **attrs)
    Recorder.emit("hooks", data.merge(event:, timestamp: Time.now.utc.iso8601(6), **attrs), dir: DIR)
  end

  def initialise(root)
    locked do
      write("#{QUEUE}/last", files(root))
      write("#{QUEUE}/database", DatabaseState.read)
    end
  end

  def before(payload)
    root = root(payload)
    return unless File.directory?("#{root}/.git")
    tree = files(root)
    locked do
      path = before_path(payload)
      raise "Duplicate tool key" if File.exist?(path)
      write(path, "author" => context(payload)["author"], "tree" => tree)
    end
  end

  # Only a positively terminal child event is eligible. A Stop for an idle
  # turn alone cannot prove that the conversation has ended.
  def finished(root, author)
    return unless root && author && root != author
    locked { write("#{QUEUE}/ended-#{key(root, author)}", true) }
  end

  def dispatch(item, current, receiver: nil, invocation: nil, parent: false, skip: nil)
    detail = item.except("report")
    detail = detail.merge("recipient" => receiver, "invocation" => invocation) if receiver
    versions = item.fetch("input_versions")
    valid, stale = versions.keys.partition { |name| current[name] == versions[name] }
    if stale.any?
      emit("diagnostic_skipped", detail, tools: stale, observed: current.slice(*stale), reason: "stale")
    end
    return [] if valid.empty?
    if skip
      emit("diagnostic_skipped", detail, tools: valid, observed: current.slice(*valid), reason: skip)
      return []
    end
    unless receiver
      queued = item.merge("input_versions" => versions.slice(*valid))
      locked { write("#{QUEUE}/pending-#{item.fetch("diag_id")}", queued) }
      return []
    end
    # Keep the full original summary when it is still current. Never
    # reintroduce an invalidated warning by renumbering or filtering a row.
    report = item.fetch("report")
    summaries = report.fetch("checkers").filter_map do |row|
      name = row.fetch("checker")
      name if row["findings"].empty? && row["inputs_unchanged"] && report["input_versions"][name] == current[name]
    end
    pages = Feedback.pages(report, only: valid + summaries)
    emit("diagnostic_sent", detail, tools: valid, observed: current.slice(*valid), route: parent ? "completed_child" : "author")
    pages
  end

  def drain(payload)
    receiver = payload["conversationId"]
    return [] unless receiver && !receiver.empty?
    locked do
      current = nil
      Dir["#{QUEUE}/pending-*"].sort.flat_map do |path|
        item = JSON.parse(File.read(path))
        root, author = item.values_at("root", "author")
        parent = root == receiver && File.exist?("#{QUEUE}/ended-#{key(root, author)}")
        next [] unless receiver == author || parent
        next [] if root && payload["rootConversationId"] && root != payload["rootConversationId"]
        File.delete(path)
        versions = Dir.chdir(root(payload)) do
          current ||= [files(Dir.pwd), DatabaseState.read]
          input_versions(*current, item.fetch("report").fetch("input_versions").keys, item["scope"])
        end
        dispatch(item, versions, receiver:, invocation: payload["invocationNum"], parent:)
      end
    end
  end
end
