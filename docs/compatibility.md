# Compatibility boundary

This is a registered-machine adapter, not transparent transport of a live
Statesman observer. It uses the published Statesman 13.3 API and Solid Objects
0.14.6. Every process must register the same classes and association names.

## Adapter contract

The six requested methods are implemented: initialize, create, last, history,
reset, and private next_sort_key. The Minitest contract test exercises their
return values, empty history, metadata, +10 keys, reload behavior, and reads
after an association has already loaded. Before/after/after-commit order is
covered with real database callbacks and fresh-process workers.

Upstream exposes [RSpec adapter shared examples](https://github.com/gocardless/statesman/blob/3a7e9b7a69a6d627e8e76e84e5c59cd0827755c8/spec/statesman/adapters/shared_examples.rb).
They were inspected and their compatible behavior covered in Minitest, but
they do **not** run unchanged:

| Upstream expectation | This adapter |
| --- | --- |
| Supplied transition class and parent accessors | Preserved |
| Persisted transition returned by create | Preserved |
| Metadata, +10 sort keys, chronological history | Preserved |
| last with force_reload and observer ordering | Preserved on the reconstructed machine |
| Calls to the original supplied observer instance | Intentionally not preserved |
| Repeated raw create from x to y regardless of current graph state | Rejected when no longer a valid transition |

Direct adapter calls still require an explicit boot registration. The
authoritative worker check deliberately makes create a validated command,
not an unconditional row append. Claiming an unchanged upstream shared-suite
pass would be inaccurate.

## Supported and tested

- Persisted parents and named initial states.
- Normal Statesman constructors with explicit transition association.
- Initial transition creation, idempotent repeated initialization, and continued history.
- Native JSON transition metadata with string keys.
- A stock transition table without an additional from_state column.
- Nullable most_recent with full unique indexes on parent/flag and parent/sort key.
- ActiveRecordQueries state scopes and uncached last/history reads.
- Six concurrent single-use and guarded self-transitions, with domain rejection.
- Atomic same-pool database callback writes, including rollback on failure.
- Inline callback exceptions after successful commit, including unrelated application rejections.
- Delayed effect delivery, independent retries, duplicate delivery, and fresh workers.
- Denied absent/cross-tenant principals, unchanged default-deny installation.
- Published-gem loading outside the workspace.

## Restrictions applications must accept

Guards execute in the caller and again in the serialized action. They must be
pure/repeatable and depend on persisted data and explicit JSON inputs.
Unsaved attributes, request Current values, original guard callback objects,
and custom observer instance state do not cross the mailbox boundary.
Symbol-key-only guards fail after JSON normalization; use string keys.

Both pre-commit and post-commit callback nesting are rejected: one actor
command may persist one transition. Enqueue a new authorized command for
follow-up work. Before/after callbacks must contain bounded database work
using the shared pool, not external I/O.

Inline callbacks are not durable jobs. A separate waiter can observe committed
completion before its worker's callback finishes or fails. Emitted callbacks
are delayed and at least once, may see later state, and need idempotency.
Keep referenced transition rows until effects finish.

Sync calls cannot join an ambient application transaction. Async acceptance
can commit with caller writes, but later execution cannot undo those writes.
All transition writers and coordinated guard data must obey the application's
ownership rules; arbitrary bypass writes are not serialized by this adapter.

Registration currently validates shared pools at registration time. Do not
change connection routing after registration; sharded or separately pooled
models are not supported. Refresh registrations after Rails class reloads.

## Not certified for 0.1.0

- Failure callback cardinality/side effects: worker validation and caller
  handling can both invoke Statesman failure callbacks; worker database writes
  in a rejected turn roll back. Do not rely on exactly-once failure callbacks.
- Custom machine constructors, overridden transition methods, polymorphic
  association layouts, composite keys, class renames, and sharding.
- Non-null/partial-index transition schema variants, serialized-text metadata,
  or Statesman's cached-current-state-column extension.
- Populating an optional existing from_state column. The adapter does not need
  it and currently leaves it untouched.
- Multiple Rails versions, production load, abrupt process death, stale-lease
  takeover, retention/migration workflows, and supervisor CLI deployment.

A published 0.1.0 should retain these boundaries unless additional tests and
implementation explicitly change them. This local candidate has not been
published or presented as universally drop-in compatible.
