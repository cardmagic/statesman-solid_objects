# Existing-primitives experiment

The earlier observer transport probes tested a stronger compatibility goal
than a useful Statesman integration necessarily needs. This experiment keeps
Solid Objects core unchanged and tests registered, reconstructible machines.

## Decisions before implementation

1. Keep the existing Active Record transitions table. A boot-registered commit
   action reloads the parent and machine, performs authoritative Statesman
   validation, runs before/after callbacks, and writes the transition.
2. Read history directly from the table, ordered by sort key. Authorize public
   reads; reads inside an already-authorized matching commit action use its
   narrowly scoped execution context.
3. Keep `most_recent`. Clear the previous row and insert the next row in the
   same transaction, using the column's nullability for old-row values.
4. Keep +10 sort keys in actor state, seeded from existing table history.
   Rejected commit actions must roll back the actor counter and table writes.
5. Compare two callback modes: normal transaction-record after-commit callbacks,
   and delayed callbacks reconstructed from an emitted effect. Measure failures
   and duplicate delivery rather than assuming they are interchangeable.
6. Use a JSON tuple of parent base-class name and scalar primary key as actor
   identity, with separate counters per transition association inside that actor.
7. Keep default-deny public policies. Pass an authenticated principal to public
   calls and bind policy checks to actor identity and operation. Registrations
   exist at boot in every process; no request-specific closures are transported.

## Behavioral experiment list

- A normal transition persists and runs callbacks around the table write.
- Concurrent attempts at a single-use transition have one winner; compare the
  same race with Statesman's Active Record adapter.
- Guarded self-transitions recheck persisted conditions in the serialized turn.
- History, query scopes, and sort keys survive fresh-process execution.
- A boot-registered machine works in a separate worker without caller objects.
- Unsaved parent attributes, request-local context, and observer instance state
  reveal the actual reconstruction restrictions.
- Callback database writes roll back with rejected or failed turns.
- Inline after-commit failure is observed after durable commit.
- Emitted callbacks survive restart and retry independently of transition state.
- Existing application transactions reject sync; async enqueue commits or
  rolls back with the surrounding application transaction and runs afterward.
- Authorization and mismatched database pools fail clearly.

The final findings and revised core prompt will distinguish necessary fixes,
optional compatibility work, and behavior already supported. This is a
prototype, not a published 0.1.0 gem or a claim of complete adapter parity.
