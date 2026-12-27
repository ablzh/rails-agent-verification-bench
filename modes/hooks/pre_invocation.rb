# frozen_string_literal: true

require_relative "checks"

begin
  payload = JSON.parse(STDIN.read)
  HookChecks.run(payload, reconcile: true)
  HookPaths.emit("hook_invocation", HookPaths.context(payload), invocation: payload["invocationNum"])
  steps = HookPaths.drain(payload).map { |page| { systemMessage: { systemMessage: page } } }
  puts JSON.generate(steps.empty? ? {} : { injectSteps: steps })
rescue StandardError => e
  HookPaths.emit("pre_invocation_error", error: e.message[0, 300])
  puts "{}"
end
