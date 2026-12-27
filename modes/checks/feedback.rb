# frozen_string_literal: true

# A number identifies one occurrence within one invocation, never a defect
# across versions. Keep messages single-line so partial logs remain verifiable.
module Feedback
  module_function

  def rows(report)
    id = report.fetch("snapshot_id")
    entries = []
    report.fetch("checkers").each do |check|
      check.fetch("findings", []).each do |finding|
        number = entries.size + 1
        location = finding.values_at("path", "line").compact.join(":")
        detail = [check.fetch("checker"), finding.fetch("rule"), location, finding.fetch("message")]
        text = detail.map { |s| s.to_s.gsub(/[\r\n\t]+/, " ") }.join(" ")
        entries << { "id" => id, "number" => number, "checker" => check["checker"],
                     "finding" => finding, "text" => "[#{id}/#{number}] #{text}" }
      end
    end
    entries
  end

  def pages(report, limit: 3_500)
    id = report.fetch("snapshot_id")
    lines = report.fetch("checkers").map do |check|
      result = if check["error"]
        "INCOMPLETE (#{check["error"].to_s.lines.first.to_s.strip})"
      elsif check["ok"]
        "PASS"
      else
        "#{check.fetch("findings").size} warning(s)"
      end
      "#{check["checker"]} #{result}"
    end
    lines.concat(rows(report).map { |entry| entry.fetch("text") })
    pages = [[]]
    size = 0
    lines.each do |line|
      if size.positive? && size + line.bytesize + 1 > limit
        pages << []
        size = 0
      end
      pages.last << line
      size += line.bytesize + 1
    end
    pages.each_with_index.map do |body, i|
      ["[Verification #{id}] #{i + 1}/#{pages.size}", *body].join("\n")
    end
  end
end
