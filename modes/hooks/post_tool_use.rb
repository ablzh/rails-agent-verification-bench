# frozen_string_literal: true

require_relative "checks"

begin
  payload = JSON.parse(STDIN.read)
  HookChecks.run(payload)
  puts "{}"
rescue StandardError => e
  HookPaths.emit("post_tool_use_error", error: e.message[0, 300])
  puts "{}"
end
