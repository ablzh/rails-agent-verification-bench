# frozen_string_literal: true

require_relative "../modes/checks/feedback"

module Delivery
  module_function

  def sessions(raw)
    { raw.fetch("conversation_id") => raw }.merge(raw.fetch("subagents", {}))
  end

  def request(content)
    prefix = "<USER_REQUEST>\n"
    return content unless content.start_with?(prefix)
    content.delete_prefix(prefix).split(%r{\n</USER_REQUEST>(?:\n|\z)}, 2).first
  end

  def received?(transcript, offset, sent)
    inputs = transcript.drop(offset).select { |e| e["type"] == "USER_INPUT" }
    return false unless inputs.one?
    actual = inputs.first.fetch("content")
    wrapped = "<USER_REQUEST>\n#{sent}\n</USER_REQUEST>"
    actual == sent || actual == wrapped || actual.start_with?(wrapped + "\n")
  end

  def messages(raw, revision_start)
    sessions(raw).flat_map do |session, record|
      record.fetch("transcript").each_with_index.filter_map do |e, i|
        type = e["type"]
        if type == "USER_INPUT"
          next unless session == raw["conversation_id"] && revision_start && i >= revision_start
          text = request(e.fetch("content"))
        else
          next unless %w[GENERIC SYSTEM_MESSAGE].include?(type) && e["status"] == "DONE"
          text = e["content"].to_s
        end
        next unless text.include?("[")
        { "session" => session, "channel" => type, "index" => i, "step" => e["step_index"],
          "at" => e["created_at"], "lines" => text.gsub("\r\n", "\n").lines(chomp: true) }
      end
    end
  end

  def trace(raw, reports, revision_start: nil, hooks: [])
    sent = hooks.select { |e| e["event"] == "diagnostic_sent" }.group_by { |e| e["diag_id"] }
    index = Hash.new { |h, k| h[k] = [] }
    messages(raw, revision_start).each do |message|
      message.fetch("lines").grep(/^\[[\w-]+\/\d+\] /).each do |line|
        index[line] << message.except("lines")
      end
    end
    reports.flat_map do |report|
      phase = report.fetch("phase", "manual")
      Feedback.rows(report).map do |entry|
        hits = index[entry.fetch("text")].select do |m|
          case phase
          when "first" then m["channel"] == "USER_INPUT"
          when "final" then false
          when "hook"
            m["channel"] != "USER_INPUT" && sent.fetch(entry["id"], []).any? { |e| e["recipient"] == m["session"] }
          else m["channel"] != "USER_INPUT"
          end
        end
        entry.except("text").merge("phase" => phase, "author" => report["author"],
          "receipts" => hits.uniq { |hit| hit["session"] })
      end
    end
  end

  def skills(raw, installed, workdir)
    sessions(raw).flat_map do |session, record|
      transcript = record.fetch("transcript")
      transcript.each_with_index.flat_map do |e, i|
        next [] unless e["type"] == "PLANNER_RESPONSE"
        Array(e["tool_calls"]).each_with_index.filter_map do |call, offset|
          next unless call["name"] == "read_file" && call.dig("args", "Path")
          path = File.expand_path(call.dig("args", "Path"), workdir)
          guide = installed.find { |skill| path == "#{workdir}/.agent/skills/#{skill}/SKILL.md" }
          next unless guide
          reply = transcript[i + 1 + offset]
          next unless reply && reply["type"] == "GENERIC" && reply["status"] == "DONE"
          range = reply["content"].to_s.match(/Showing lines (\d+)-(\d+) of (\d+)|Total Lines:?\s+(\d+)/i)
          next unless range
          { "skill" => guide, "session" => session, "step" => reply["step_index"],
            "from" => range[1], "to" => range[2], "total" => range[3] || range[4] }
        end
      end
    end
  end
end
