---
name: rails-hotwire-stimulus
description: Use when building or editing Turbo Frames, Turbo Streams, ActionCable broadcasts, Stimulus controllers, or view fragment caching in Rails.
---

# Hotwire, Stimulus & Fragment Caching in Rails

## 1. Turbo Frames and Turbo Streams
- Anchor every Turbo Frame and Stream target with consistent `dom_id(record, :prefix)` helpers shared between initial HTML renders and stream responses.
- Support both `format.turbo_stream` and `format.html` fallback on form submissions so progressive enhancement and non-JS tests both work cleanly.
- Scope ActionCable / Turbo Stream broadcasts to the exact authorized stream (tenant/board/user) and emit them after commit so subscribers never race uncommitted data.

## 2. Stimulus controller hygiene
- Declare `static targets`, `static values`, and `static classes` explicitly; read state from `data-*` values rather than scraping rendered text.
- Clean up event listeners, timers, observers, and transient DOM state in `disconnect()` so Turbo Drive navigation and cache restoration stay idempotent.
- Guard optional targets (`this.hasFooTarget`) before touching them and keep DOM updates resilient when Turbo renders a cached preview before fresh HTML arrives.

## 3. Viewer-aware fragment caching
- Include every viewer-dependent input in cache keys: locale, timezone, user permissions/role, or feature state—whenever rendered HTML varies by viewer.
- Touch parent associations (`belongs_to :parent, touch: true`) or include child collection digest/counts in cache keys so updates invalidate stale fragments immediately.

## Done when
Stream targets match `dom_id`, broadcasts are commit-safe and scoped, Stimulus controllers clean up on `disconnect()`, and fragment caches vary cleanly by every viewer-specific attribute.
