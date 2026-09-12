# Changelog

## 0.1.0 - 2026-09-12

- Add SQLite, PostgreSQL, and MySQL CI with gated version-tag publishing to
  RubyGems through OIDC and automatic GitHub Releases.
- Introduce a Rails-only registered-machine Statesman adapter backed by Solid
  Objects mailboxes, fenced commit actions, and Active Record transition rows.
- Require Solid Objects 0.14.6 for correct post-commit callback error handling.
- Preserve ordered transition history and state queries, with serialized
  authoritative validation and explicit default-deny authorization.
- Offer inline or emitted after-commit callbacks with documented reconstruction,
  transaction, and at-least-once delivery boundaries.
- Use the stock transition schema, support initial transitions, provide an
  authorized machine factory, reject callback write re-entry, and preserve
  unrelated application rejection errors.
