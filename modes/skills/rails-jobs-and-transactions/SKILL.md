---
name: rails-jobs-and-transactions
description: Use when writing ActiveJob background jobs, ActiveRecord callbacks, transactions, scheduled sweeps, or cleanup/cascading deletion flows in Rails.
---

# Rails Background Jobs, Transactions & Atomic Cleanup

## 1. Enqueue jobs only after the transaction commits
- Enqueue background jobs from `after_commit` (or `enqueue_after_transaction_commit = true` / outside `ActiveRecord::Base.transaction`) so workers never fetch uncommitted or rolled-back rows.
- Keep outbound I/O (HTTP requests, webhooks, push delivery, mailers) outside database transactions to avoid holding locks across network waits.

## 2. Design jobs for retries and missing records
- Make `perform` idempotent: running the same job twice with the same arguments must produce the same final state without duplicate side effects (use unique constraints, state columns, or `with_lock` / atomic `update_all` guards).
- Handle records deleted or cancelled between enqueue and execution (`discard_on ActiveJob::DeserializationError` or early return when the parent account/resource is inactive).
- Use `retry_on` with backoff for transient network/delivery errors and bounded attempts; distinguish permanent 4xx failures from retryable 5xx/timeout errors.

## 3. Keep cascades and windowing atomic
- Wrap multi-table state transitions or cleanups in a single `transaction` so partial failures cannot strand orphaned rows.
- For time-windowed batching or periodic sweeps, lock or atomically claim eligible rows (`where(...).update_all` or row-level locks) and verify boundary conditions (exact window start/end, overlapping windows, empty batches).

## Done when
No job enqueues inside an uncommitted transaction, duplicate execution is harmless, missing/cancelled records fail safely, and multi-row mutations stay atomic.
