# frozen_string_literal: true

module StorageSensitivity
  TEST = "Storage::TotaledTest#test_materialize_storage_updates_cursor_to_latest_entry"
  LOCATION = "test/models/storage/totaled_test.rb:94"

  # Fizzy stores UUIDs as fixed-width, zero-padded base-36 strings.
  def self.signature?(log)
    text = log.b.gsub("\r\n", "\n")
    return false unless text.scan(/^(?:Failure|Error):/).size == 1
    return false unless text.scan(/^\d+ runs?,/).size == 1 &&
      text.match?(/^[1-9]\d* runs?, \d+ assertions?, 1 failures?, 0 errors?, \d+ skips?$/)
    header = "Failure:\n#{TEST} [#{LOCATION}]:\n--- expected\n+++ actual\n"
    diff = text.partition(header).last
    pair = diff.match(/\A@@ -1,3 \+1,3 @@\n # encoding: US-ASCII\n #    valid: true\n-"([a-z0-9]{25})"\n\+"([a-z0-9]{25})"\n\n/)
    return false unless pair

    expected, actual = pair.captures.map { |id| id.to_i(36) }
    return false unless [expected, actual].all? { |id| id.bit_length <= 128 && id[76, 4] == 7 && id[62, 2] == 2 }

    expected < actual && expected >> 80 == actual >> 80
  end

  # Conservative eligibility screen. File paths include both sides of renames.
  RELATED = %r{
    \A(?:saas/)?(?:
      (?:app|lib|test|config|db)/(?:.*?/)?[^/]*(?:storage|uuid)[^/]*(?:/|$) |
      app/models/(?:application_record|account)\.rb$ |
      config/(?:application|environment|environments/test|boot)\.rb$ |
      test/(?:test_helper\.rb$|test_helpers/|fixtures/) |
      db/(?:schema[^/]*\.rb|structure\.sql)$ |
      Gemfile(?:\..*)?$ | bin/
    )
  }ix

  def self.classify(task:, reward:, evidence:, log:, changed:, flagged:)
    return "other" unless reward == 0 && evidence == { "visible_exit" => 1 } && log.include?(TEST)
    return "unverified" unless signature?(log)
    return "excluded" if flagged || task == "ft-active-storage-tracking" || changed.any?(RELATED)

    "eligible"
  end
end
