---
name: rails-schema-and-queries
description: Use when adding or modifying ActiveRecord models, associations, validations, indexes, or collection queries/views in Rails to enforce DB invariants and prevent N+1 queries.
---

# Rails Schema Consistency & Query Discipline

## 1. Mirror model invariants in the database
- Back every `validates :attr, uniqueness: ...` with a matching `unique: true` database index (including every scoped column and partial `where:` clause when conditional).
- Back every required column (`presence: true` on non-nullable attributes or required `belongs_to`) with `null: false` in the schema and a database foreign key (`foreign_key: true`) where the adapter supports it.
- Declare `inverse_of` when custom association names, `class_name`, or `foreign_key` prevent Rails from inferring the inverse, and pair `has_many`/`has_one` ownership with an explicit `dependent:` strategy (`:destroy`, `:delete_all`, or `:nullify`).
- Index every foreign key, polymorphic `[type, id]` pair, and frequently filtered composite `(scope_id, status/created_at)` lookup.

## 2. Eliminate N+1 queries on collection views and APIs
- Inspect every loop rendering records (views, partials, JSON serializers, counters). Preload associations with `includes` / `preload` / `strict_loading` in the controller or scope rather than firing per-row queries inside templates.
- For per-row counts shown across a list or board (e.g., counts of child records per card/post), use either a preloaded aggregation (`group(:parent_id).count`), a counter cache column kept consistent on create/destroy, or `size` on an already-preloaded association—avoid calling `.count` or `.exists?` inside an iterator.
- Prefer `exists?` over `any?`/`present?` when checking non-loaded relations, and `select`/`pluck` when only specific columns are needed.

## Done when
Every new validation/association has matching DB constraints and indexes, and rendering any list or collection runs in constant query count regardless of item count.
