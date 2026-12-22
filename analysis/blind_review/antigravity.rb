# frozen_string_literal: true

require_relative "subscription"

module BlindReview
  class Antigravity < Subscription
    SETTINGS = JSON.generate(useG1Credits: false, allowNonWorkspaceAccess: false).freeze
    PART_BYTES = 120_000

    def self.available(text, family)
      windows = {}
      text.lines.each do |line|
        bucket, label, value = line.chomp.split("\t").map(&:strip)
        next unless bucket.match?(/\b#{Regexp.escape(family)}\b/i)
        name = case label
        when /week/i then "weekly"
        when /five hour|5.?h/i then "five_hour"
        end
        next unless name
        raise "Malformed #{family} quota" unless value&.match?(/\A\d{1,3}%\z/)
        windows[name] = [windows[name], value.to_i].compact.min
      end
      self.quota!(windows.values_at("five_hour", "weekly"))
    end

    # The pinned agy transport can shorten large messages. Bound every turn
    # and put the opaque case ID at the end of the final one.
    def self.messages(packet)
      text = "#{RUBRIC}\n\n#{JSON.generate(packet)}"
      pieces = []
      until text.empty?
        part = text.byteslice(0, PART_BYTES)
        part = part.byteslice(0, part.bytesize - 1) until part.valid_encoding?
        pieces << part
        text = text.byteslice(part.bytesize..)
      end
      return pieces if pieces.one?
      pieces.each_with_index.map do |part, i|
        action = i == pieces.size - 1 ? "Join all parts in order and answer now." : "Reply only ACK and wait for the next part."
        "Part #{i + 1}/#{pieces.size}. #{action}\n#{part}"
      end
    end

    def session(packet = nil)
      isolated do
        family = model.start_with?("claude-") ? "Claude" : "Gemini"
        models = capture("models")
        raise "Model unavailable in Antigravity" unless models.scan(/[\w.-]+/).include?(model)
        quota = self.class.available(capture("usage"), family)
        next quota unless packet

        Dir.mkdir("#{@dir}/.agents", 0o700)
        hook = { type: "command", command: %q(printf '%s\n' '{"decision":"deny","reason":"Blind review only"}') }
        BlindReview.write("#{@dir}/.agents/hooks.json", { "review" => { "PreToolUse" => [{ matcher: ".*", hooks: [hook] }] } })
        BlindReview.write("#{@dir}/schema.json", SCHEMA)
        pieces = self.class.messages(packet)
        yield quota
        run("--settings", SETTINGS, "--mode=plan", "--disable-slash-commands", "--model", model,
            "--input-format", "stream-json", "--output-format", "stream-json",
            "--json-schema", "schema.json", "--print-timeout", "#{TIMEOUT}s", timeout: TIMEOUT + 10) do |input, output|
          # Drain the response stream while writing. Large packets exceed a pipe buffer.
          writer = Thread.new do
            pieces.each { |text| input.puts JSON.generate(event: "user", message: { role: "user", content: text }) }
          ensure
            input.close
          end
          writer.report_on_exception = false
          answer = decode(output, pieces.size)
          writer.value
          answer
        end
      end
    end

    def decode(output, count)
      id = nil
      results = []
      output.each_line do |line|
        event = Subscription.parse(line)
        case event["event"]
        when "init"
          raise "Unexpected Antigravity model" if id || event.dig("init", "model") != model
          id = event.fetch("conversation_id")
        when "step_update"
          step = event.fetch("step_update")
          raise "Unexpected Antigravity tool or step" if !id || step["conversation_id"] != id || step["tool_name"] ||
            !%w[user_input agent_response checkpoint thinking].include?(step["step_type"])
        when "result"
          result = event.fetch("result")
          raise Paused, "Antigravity quota exhausted" if result["error"].to_s.match?(/quota|resource_exhausted|rate.?limit|429/i)
          raise "Invalid Antigravity result" unless id && result["conversation_id"] == id && result["status"] == "SUCCESS"
          results << result
        else
          raise "Unknown Antigravity event"
        end
      end
      raise "Incomplete Antigravity reply" unless results.size == count &&
        results[0...-1].all? { |r| r["response"].to_s.strip == "ACK" }
      final = results.last
      report = final.fetch("structured_output")
      raise "Conflicting structured output" unless report == Subscription.parse(final.fetch("response"))
      response(id, final.fetch("usage"), report)
    end
  end
end
