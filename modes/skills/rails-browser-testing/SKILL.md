---
name: rails-browser-testing
description: Use when writing, fixing, or debugging Capybara / headless Chromium system tests, Turbo/Stimulus UI interactions, or time/rate-limit browser flows in Rails.
---

# Deterministic Rails Browser & System Tests

## 1. Synchronize on observable DOM state
- Rely on Capybara's built-in waiting matchers (`assert_selector`, `assert_no_selector`, `assert_text`, `assert_current_path`) after clicks, form submits, or Turbo Stream updates—never add arbitrary `sleep` calls.
- Wait for a concrete post-action DOM change (new element, updated `data-*` attribute, disabled/enabled state, or removed spinner) before issuing the next interaction or asserting database state.

## 2. Isolate browser, clock, and rate-limit state
- Use `travel_to` / `freeze_time` with explicit timezones when testing relative timestamps, clocks, or expiration windows, and reset time cleanly at test end.
- Reset cache-backed state (rate limiters, `Rails.cache`, cookies/sessions) when tests exercise throttling or authentication flows so test order cannot cause flakiness.
- When testing drag-and-drop, keyboard focus, or live broadcasts, assert the persisted server state after reload in addition to the immediate client DOM update.

## 3. Keep system tests fast and focused
- Verify business rules and edge cases in fast model/controller/integration tests; reserve Chromium system tests for real browser behavior (JS/Stimulus, Turbo Streams, focus, layout, multi-step UI flows).
- Confirm existing system tests remain untouched unless the ticket explicitly changes that UI contract.

## Done when
Browser flows pass deterministically across repeated runs without `sleep`, assert both live DOM updates and persisted state, and leave no clock or cache leakage.
