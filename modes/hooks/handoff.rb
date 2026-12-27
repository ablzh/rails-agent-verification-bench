# frozen_string_literal: true

require_relative "checks"

begin
  payload = JSON.parse(STDIN.read)
  HookChecks.run(payload, reconcile: true, closing: true)
  HookPaths.locked do
    Dir["#{HookPaths::QUEUE}/pending-*"].each do |path|
      item = JSON.parse(File.read(path))
      HookPaths.emit("diagnostic_skipped", item.except("report"), tools: item.fetch("input_versions").keys, reason: "no_next_invocation")
      File.delete(path)
    end
    HookPaths.emit("hook_handoff")
  end
  puts "{}"
rescue StandardError => e
  HookPaths.emit("handoff_error", error: e.message[0, 300])
  puts "{}"
end
