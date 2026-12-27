# frozen_string_literal: true

require_relative "checks"

begin
  payload = JSON.parse(STDIN.read)
  HookPaths.emit("turn_stop", HookPaths.context(payload), idle: payload["fullyIdle"],
    termination: payload["terminationReason"], failed: !!payload["error"])
  puts "{}"
rescue StandardError => e
  HookPaths.emit("stop_error", error: e.message[0, 300])
  puts "{}"
end
