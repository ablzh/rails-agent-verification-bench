# frozen_string_literal: true

require_relative "checks"

begin
  payload = JSON.parse(STDIN.read)
  HookPaths.initialise(HookPaths.root(payload))
  puts "{}"
rescue StandardError => e
  HookPaths.emit("initialize_workspace_error", error: e.message[0, 300])
  puts "{}"
end
