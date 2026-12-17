---
name: rails-safe-migrations
description: Use when writing ActiveRecord migrations, backfilling existing rows, changing column nullability, removing columns, or maintaining multi-adapter Rails schemas.
---

# Safe Rails Migrations & Data Backfills

## 1. Keep migrations decoupled from live models
- Define minimal inline anonymous classes (`Class.new(ActiveRecord::Base) { self.table_name = "..." }`) or raw SQL inside data migrations so future model validations, scopes, callbacks, or default scopes never break historical migrations.
- Process backfills in bounded batches (`in_batches(of: 1000)` / `update_all`) and make data backfills idempotent (safe if re-run over partially migrated rows).

## 2. Roll out schema changes safely
- Adding `null: false` to an existing table: add the column nullable (or with a safe default), backfill existing rows, and then enforce `change_column_null ..., false`.
- Dropping a column from an active model: declare `self.ignored_columns += %w[...]` on the model before removing the column so live schema caches never query removed columns.
- Write reversible migrations (`change` with reversible helpers, or explicit `up`/`down` when transforming data). Always supply column types on `remove_column` and `remove_index`.

## 3. Respect adapter differences and schema files
- Guard adapter-specific SQL (e.g., MySQL fulltext indexes, SQLite limitations) explicitly with `connection.adapter_name` so both test and target adapters prepare cleanly.
- After editing migrations, run `bin/rails db:migrate` (and `db:test:prepare`) and confirm the resulting `db/schema.rb` (or adapter schema) reflects only the intended change.

## Done when
Every migration runs cleanly on both an empty database and populated legacy rows, rolls back cleanly where reversible, and leaves `db/schema.rb` consistent.
