# Design: existing-primitives Statesman integration

Status: unpublished 0.1.0 registered-machine adapter, not full drop-in compatibility. Decisions were
outlined in [the experiment plan](prototype-plan.md) before implementation;
this document records the resulting design and evidence. It supersedes the
earlier conclusion that original-observer transport blocks any integration.

## 1. Transitions stay in Active Record

Keep the transitions table and Rails model/query surfaces. The actor handler
only reads application records and stages intents. A boot-registered
`commit_action` reloads the parent, constructs its registered state machine,
revalidates the transition and guards, invokes before/after observers, and
writes the transition. Those writes and actor state commit together.

The authoritative check belongs in this serialized action, not only in the
caller's `Machine#transition_to!`. When it was removed experimentally, both
single-use-transition and guarded-self-transition races admitted all six
callers. With it present, each admitted one caller and rejected five.

The caller's observer is not serialized. A worker-local execution context
routes the reconstructed machine's adapter back into the current commit
action without recursively sending another actor message. It is scoped with
`ensure`, restricted to the matching registration and parent, and not a
request-local registry pretending to be durable transport.

The adapter uses the stock transition schema. The actor captures the source
state in the emitted effect arguments, so delayed callbacks need no extra
`from_state` column. This relies on the same sole-writer premise as the counter.

## 2. Reads go directly to the transitions table

`last` and `history` use uncached Active Record queries ordered by `sort_key`.
They do not enqueue actor queries. The actor is the sole transition writer,
so committed table rows are the useful public read model.

Both read methods call the application's `authorize_query` policy, except
inside the matching, already-admitted worker execution. Both callback modes
can read that machine's state. Reads are current at the database query, not
linearizable mailbox barriers relative to work still queued. `force_reload`
has no extra effect because these methods do not cache. `reset` is a no-op.
Cross-record `ActiveRecordQueries` scopes remain ordinary application queries
and need the application's usual tenant scoping.

## 3. Keep most_recent, remove contention workarounds

Keep `most_recent` and normal uniqueness protection for query compatibility.
Clear the old true row before inserting the new true row, inside the same
transaction. Use `nil` for nullable columns and `false` for non-nullable ones.
The tested schema uses a nullable column and a full unique index on parent
and `most_recent`, portable across the three databases.

There is no MySQL temporary write of a new row's flag, partial-index check,
`requires_new` transaction, or Statesman conflict retry loop in this adapter.
The mailbox removes competing transition writers, not the need to maintain
the query marker. Core still uses its own SQL locks/fencing and retry policy.
Other writers bypassing the actor invalidate the premise.

## 4. Persist +10 sort keys in actor state

The actor stores counters keyed by transition association. On first use, seed
from that association's highest existing `sort_key`; then increment by ten.
Different registrations sharing the same history share its counter. Failed
or rejected commit actions roll back the counter as well as application writes.

Initial-transition creation is a separate mailbox operation. It returns an
existing first transition when history already exists; otherwise it persists
the named initial state without demanding a self-transition in the graph.

Fresh OS-process workers produced keys 10 and 20 and ordered history after
restart. No actor eviction/restart resets the durable counter. External table
imports, deleting actor state, and mixing actor/non-actor writers require a
separate migration or recovery procedure; they are not supported workflows.

## 5. Offer two explicit after_commit boundaries

Inline mode uses Statesman's `ActiveRecordAfterCommitWrap` through
`add_transaction_record` on the connection executing the fenced turn. The
observer runs after SQL commit: measured transaction depths were 1 for
before/after and 0 for after_commit. It runs on the reconstructed machine,
not the original caller object. It is not a durable callback queue, and a
remote caller's receipt of completion need not wait for that worker callback.

Effect mode stages `emit(:statesman_after_commit, ...)` in the actor handler.
The outbox entry commits with the transition. An effect worker reconstructs
the machine and exact transition row later. Tests prove fresh-process
delivery, independent retries, repeated side effects, and observation of
later transition history. Handlers must be idempotent. Transition rows must
remain available until effects finish.

Neither mode permits callbacks to reuse a transition write, including before/
after callbacks while the transaction is open. A single-use write guard rejects
re-entry clearly; failures inside the transaction roll back the original write.
Follow-up transitions need a separate authorized actor message.

Core 0.14.6 fixes the demonstrated post-commit exception masking, and is now
the minimum dependency. Tests verify the original RuntimeError and unrelated
application Rejected exceptions while the transition remains committed. The
adapter translates only its recognized validation rejection codes.

## 6. One actor per persisted parent

The actor type is `statesman-transition`; its ID is a JSON tuple of the
parent's base-class name and scalar primary key converted to a string.
`Order(42)` and `Invoice(42)` have different identities. STI subclasses share
their base table's record identity. Association counters allow multiple
machines on that parent without multiple independent writers.

Boot registrations map trusted names to model/machine classes. Messages carry
registration name, parent ID, target state, and JSON metadata, not class names
to constantize. The actor verifies that the resolved parent matches its own
ID. Missing registration, mismatched transition classes, and unsaved/wrong-class
parents fail clearly. Composite keys, sharding, and class renames are outside
the tested identity contract. The same-pool registration check deliberately
rejects separate pools even if their URLs identify the same database.

## 7. Explicit default-deny authorization

Installation does not replace core's denying policies. The application must
provide `authorize_message` and `authorize_query` and pass a trusted principal
to public calls. The example policy binds permissions to parent class, parent
ID, tenant, and allowed operations. More complex applications must also check
the registration/transition permissions in message arguments.

The internal execution context only allows matching reads and fenced commit
writes for previously admitted work. It does not reconstruct the caller's
principal or silently forward `Current`. Worker-time revocation checks, when
required, belong in explicit persisted business policy. Tests deny missing
principals and cross-tenant reads/writes before actor creation.

## Compatibility boundary

This design trades original-object identity and ambient transaction semantics
for durable, independently executable commands. That is useful integration,
but not the entire upstream adapter contract. Repeated guards, JSON metadata,
failure callback behavior, and callback identity restrictions are listed in
[compatibility](compatibility.md). Historical prototype findings remain in
[the dated investigation](findings.md); current results are in
[verification](verification.md).
