# frozen_string_literal: true

# Verifier only. Run the pinned tests with a ready destination for the
# simulated gesture. A board can be visible before its eager frames load.
require_relative "verification_test"

module DropFrame
  private

  def drag(card, onto:)
    # A static destination needs no wait. Minitest can normalize a nonzero
    # exit to 1, so signal an incomplete measurement to grade.rb explicitly.
    target = find(:id, onto, visible: :all)
    pending = 'turbo-frame[src]:not([loading="lazy"]):not([complete])'
    unless target.has_no_css?(pending, visible: :all, wait: 5)
      File.write(File.join(ENV.fetch("LOGS"), "drop_frame_timeout"), "timeout\n")
      raise "Verifier timed out waiting for the drop destination"
    end
    super
  end
end

VerifierTest.prepend(DropFrame)
