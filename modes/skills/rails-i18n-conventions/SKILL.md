---
name: rails-i18n-conventions
description: Use when adding internationalization, locales, translation YAML files, localized routes, or date/time/number formatting in Rails.
---

# Rails I18n Conventions

## 1. Scope locales safely per request, mailer, and job
- Wrap locale switches in `I18n.with_locale(locale) { ... }` (for example in an `around_action`, mailer, or job) rather than mutating global `I18n.locale = ...` without guaranteed restoration.
- Validate requested locales against `I18n.available_locales` and fall back cleanly to `I18n.default_locale` for unsupported or blank values.

## 2. Keep translation keys structured and complete
- Organize keys in `config/locales/<locale>.yml` (or split per domain) matching Rails lazy lookup paths (`t(".title")`) in views and controllers, and localize dates/times/numbers via `l(...)` rather than hard-coded format strings.
- Provide required pluralization keys for each target locale (remembering languages like Japanese use `other`, while English uses `one`/`other`) and keep interpolation placeholders (`%{count}`, `%{name}`) identical across locales.
- Mark HTML-safe translations with the `_html` key suffix so Rails escapes interpolated parameters automatically.

## 3. Verify missing keys and fallback behavior
- Test both the default locale and each newly supported locale, asserting key presence and verifying that missing/unsupported locales fall back cleanly without raising unhandled exceptions or leaking raw `translation missing` strings.

## Done when
Locale switching never leaks across requests/tests, all new UI/mailer strings use `t`/`l` with valid pluralization and interpolation, and fallback behavior is covered by tests.
