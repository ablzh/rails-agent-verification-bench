---
name: rails-auth-api-security
description: Use when adding or modifying Rails controllers, authorization checks, public vs authenticated boundaries, JSON APIs, exports/imports, or outbound HTTP/webhook calls.
---

# Rails Authorization, API Boundaries & Security

## 1. Scope every lookup through the caller's tenant and role
- Fetch records through the authorized scope (`Current.account`, `Current.user.accessible_boards`, etc.) rather than unscoped `Model.find(params[:id])`.
- Enforce authorization at the controller action boundary before mutating or rendering data; verify both unauthenticated guests and authenticated users from another account/role receive the expected `403`/`404`/redirect response.
- When a resource exposes a public/shared boundary (e.g., published board or token URL), isolate public routes/controllers explicitly and ensure revoking/unpublishing immediately blocks further access and never leaks private fields or write actions.

## 2. Keep APIs, exports, and parameters strict
- Permit only explicit `params.expect(...)` / `params.require(...).permit(...)` keys—never pass raw `params` or unpermitted hashes into model creation, updates, or SQL fragments.
- Keep API serialization explicit: return only documented attributes and stable types, paginate collection endpoints, and avoid leaking internal tokens, emails, or cross-tenant IDs.
- Validate imported or user-supplied payloads (schema, size limits, ownership) before persisting.

## 3. Protect outbound network calls and views
- Validate and resolve outbound URLs (webhooks, push endpoints, remote fetches) against SSRF protections (blocking private/loopback/link-local IPs and unsafe schemes) using the app's existing address guard when present.
- Escape untrusted text in views; avoid raw SQL string interpolation, `html_safe` on user input, or `redirect_to` with unvalidated external URLs.

## Done when
Every endpoint enforces tenant and role scoping, public boundaries fail closed on revocation, inputs are strictly permitted, and outbound requests enforce URL/SSRF rules.
