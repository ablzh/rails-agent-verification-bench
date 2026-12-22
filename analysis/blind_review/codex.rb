# frozen_string_literal: true

require_relative "subscription"

module BlindReview
  class Codex < Subscription
    OPTIONS = ["app-server", "--listen", "stdio://", "-c", 'forced_login_method="chatgpt"',
               "-c", 'web_search="disabled"', "-c", 'approval_policy="never"', "-c", 'sandbox_mode="read-only"',
               "-c", "features.shell_tool=false", "-c", "features.apps=false", "-c", "features.plugins=false",
               "-c", "features.memories=false", "-c", "features.multi_agent=false",
               "-c", "features.request_permissions_tool=false"].freeze

    # Do not let a funded account automatically spill into paid credits.
    def self.available(account, snapshot)
      raise "Expected a personal ChatGPT login" unless account["type"] == "chatgpt" &&
        %w[plus pro prolite promax go free].include?(account["planType"])
      limits = snapshot.fetch("rateLimits")
      raise Paused, "Included ChatGPT usage unavailable" unless snapshot["ordinaryUsageAllowed"] == true &&
        !limits["spendControlReached"] && !limits["rateLimitReachedType"]
      credits = limits["credits"]
      raise Paused, "Paid credit fallback cannot be excluded" unless credits.is_a?(Hash) &&
        credits["hasCredits"] == false && credits["unlimited"] == false
      self.quota!(limits.values_at("primary", "secondary").compact.map do |window|
        used = window.fetch("usedPercent")
        raise "Malformed ChatGPT quota" unless used.is_a?(Numeric)
        100 - used
      end)
    end

    def receive
      raw = @output.gets or raise "Codex closed its stream"
      event = Subscription.parse(raw)
      if event["error"] || event["method"] == "error"
        info = event["error"] || event.dig("params", "error")
        raise Paused, "Codex quota exhausted" if info.to_s.match?(/usageLimitExceeded|usage limit|rate.?limit/i)
        raise "Codex reported an error"
      end
      raise "Unexpected Codex tool or approval request" if event["method"] && event.key?("id")
      raise "Codex changed model" if event["method"] == "model/rerouted"
      event
    end

    def rpc(id, method, params = {})
      @input.puts JSON.generate(id: id, method: method, params: params)
      loop do
        event = receive
        return event.fetch("result") if event["id"] == id
        notification(event)
      end
    end

    def notification(event)
      params = event["params"] || {}
      case event["method"]
      when "item/started", "item/completed"
        item = params.fetch("item")
        raise "Unexpected Codex tool or item" unless %w[userMessage reasoning agentMessage].include?(item["type"])
        if event["method"] == "item/completed" && item["type"] == "agentMessage" && item["phase"] != "commentary"
          raise "Multiple final answers" if @answer
          @answer = item.fetch("text")
        end
      when "thread/tokenUsage/updated"
        @usage = params.fetch("tokenUsage").fetch("total")
      when "turn/completed"
        @finished = params.fetch("turn")
      end
    end

    def session(packet = nil)
      isolated do
        run(*OPTIONS, timeout: packet ? TIMEOUT : 60) do |input, output|
          @input, @output = input, output
          @finished = @answer = @usage = nil
          rpc(1, "initialize", clientInfo: { name: "rails_blind_review", version: "1.0.0" })
          input.puts JSON.generate(method: "initialized")
          account = rpc(2, "account/read", refreshToken: false).fetch("account")
          quota = self.class.available(account || {}, rpc(3, "account/rateLimits/read"))
          next quota unless packet

          thread = rpc(4, "thread/start", model: model, modelProvider: "openai", cwd: @dir,
            ephemeral: true, sandbox: "read-only", approvalPolicy: "never", developerInstructions: RUBRIC)
          raise "Unexpected Codex model or sandbox" unless thread.values_at("model", "modelProvider", "approvalPolicy") ==
            [model, "openai", "never"] && thread.dig("sandbox", "type") == "readOnly"
          id = thread.fetch("thread").fetch("id")
          yield quota
          turn = rpc(5, "turn/start", threadId: id, model: model, outputSchema: SCHEMA,
            input: [{ type: "text", text: JSON.generate(packet) }]).fetch("turn")
          notification(receive) until @finished
          raise "Codex turn incomplete" unless @finished["status"] == "completed" &&
            @finished.fetch("id") == turn.fetch("id") && @answer && @usage
          response(id, { "input_tokens" => @usage.fetch("inputTokens"), "output_tokens" => @usage.fetch("outputTokens"),
            "cached_tokens" => @usage["cachedInputTokens"], "thinking_tokens" => @usage["reasoningOutputTokens"] },
            Subscription.parse(@answer))
        end
      end
    end
  end
end
