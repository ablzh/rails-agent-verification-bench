# frozen_string_literal: true

# Reference-only regression probe. Pause the real Turbo render in Chrome,
# then let it finish while the verifier is preparing the gesture.
module DelayedDropFrame
  private

  def on_the_board(...)
    browser = page.driver.browser
    script = browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)
      document.addEventListener("turbo:before-frame-render", event => {
        if (event.target.id !== "closed_column" || window.resumeColumn) return
        event.preventDefault()
        window.resumeColumn = event.detail.resume
        event.target.dataset.paused = "true"
      })
    JS
    super
  ensure
    browser.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: script.fetch("identifier")) if script
  end

  def drag(card, onto:)
    target = find(:id, onto, visible: :all)
    if target.has_css?("turbo-frame#closed_column", visible: :all, wait: 0)
      target.assert_selector("turbo-frame[data-paused]", visible: :all)
      delay = Integer(ENV.fetch("FRAME_DELAY_MS"))
      page.execute_script("setTimeout(window.resumeColumn, arguments[0])", delay) if delay.positive?
      warn "Delayed destination frame"
    end
    super
  end
end

VerifierTest.prepend(DelayedDropFrame)
