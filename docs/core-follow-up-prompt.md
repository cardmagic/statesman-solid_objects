# Fresh Codex session prompt

Historical handoff: the concrete bug was fixed and released in Solid Objects
0.14.6 on September 12. Do not use this prompt as an outstanding task.

Fix Solid Objects' handling of errors raised **after a fenced actor turn has
already committed**. A Statesman integration prototype demonstrated this
specific bug using existing primitives. Do not start by adding caller-bound
execution, arbitrary Ruby-object transport, a new event API, or synchronous
joining of ambient Active Record transactions.

## Repositories and scope

Work in `~/Sites/solid_objects/solid-objects-ruby/`. Read
`~/Sites/solid_objects/AGENTS.md`, the repository's `AGENTS.md`, and the TDD
skill at `~/.claude/skills/tdd/SKILL.md` before changing code. Follow the
workspace's applicable skills and preserve all existing edits. Use the repo's
Minitest workflow for TDD. Proceed through the scoped red/green cycle without
per-test approval; stop if a materially broader API decision is needed.

Read the sibling prototype's `docs/findings.md`, `docs/design.md`,
`test/prototype_test.rb`, and `lib/statesman/solid_objects/execution.rb` in
`~/Sites/solid_objects/statesman-solid-objects/`. The prototype currently uses
core 0.14.5 at `e7b7ab7634cd2980de277fcfa9217d93c9c3aa52`; verify the current
checkout rather than assuming it still has the bug.

Keep Statesman a dependency of the standalone adapter only. Do not add it to
core, patch Statesman, publish a release, push commits/tags, deploy, or open a
PR. You may update the sibling's specific regression expectation after the
core fix, but do not expand this into finishing/publishing the adapter.

## What the prototype already proves

Using only an actor mailbox, a registered commit action, Active Record
transaction callbacks, and emitted effects:

- A registered machine can be rebuilt from persisted data in a fresh worker.
- Six racing transitions yield one success and five domain rejections, versus
  five storage conflicts with the stock Active Record adapter.
- Before/after database callbacks commit or roll back with actor state.
- Existing Rails transaction callbacks provide inline after-commit timing.
- Existing effects provide deferred, retryable callback delivery.
- Existing async enqueue commits/rolls back with application writes, while
  actual execution occurs later.

Do not reframe these working capabilities as missing core APIs. The prototype
passes 28 scenarios on SQLite, PostgreSQL, and MySQL; some are characterization
tests for restrictions and the bug, not evidence of full Statesman parity.

## Reproduce the bug independently of Statesman

Inspect `Executor#call`, `Executor#complete`, `fail_message`,
`matching_claim!`, `Lease#fenced_transaction`, and activation/synchronous
invocation cleanup. Also read `docs/correctness.md`, `docs/architecture.md`,
and the commit-action/effect documentation.

A commit action registers a Rails after-commit callback. SQL commits actor
state, application rows, and message completion, and deletes the claim. The
callback then raises. Executor treats it as a pre-commit failure and tries to
fail a message whose claim is already gone. The original exception is masked
as `SolidObjects::LostActivation: message claim changed`.

The sibling test named "an inline after-commit exception is masked as lost
activation after persistence" demonstrates this. It currently asserts the
bug to keep the characterization suite green. The message stays completed
and a subsequent transition succeeds; do not claim observed durable data
corruption.

Write a focused core regression FIRST, using a normal test Active Record
model callback or transaction callback inside a registered commit action.
No Statesman dependency or mocks bypassing real transaction/cleanup behavior.
Watch it fail for this exact reason before implementing a fix.

## Required semantics

Design the smallest fix and make the boundary explicit:

1. Distinguish a transaction that rolled back from one that committed before
   a callback or post-commit reporting step raised. Do not infer commitment
   merely from reaching the end of the transaction block before SQL commit.
2. A committed turn must not enter the pre-commit rejection/failure path,
   restore its old actor snapshot, requeue its business action, create a false
   dead letter, or report missing claim ownership as the callback error.
3. Preserve a truthful completed message/result and committed state. A
   callback error cannot retroactively roll back those writes.
4. Preserve useful original exception class, message, and cause/backtrace.
   A process executing the failing callback must expose that failure through
   an explicit error/reporting path. Decide and document whether its direct
   caller receives the original error or a dedicated post-commit error.
5. A separate waiter may already have observed completion before the worker
   callback fails. Do not promise identical exception delivery to every
   caller or add distributed acknowledgement machinery to pretend otherwise.
   Provide or reuse an observable worker diagnostic without relabeling the
   committed message as a failed actor turn.
6. Leave the activation either consistent with committed state or safely
   discarded/reloaded. Preserve lease/claim cleanup and later mailbox progress.
7. Pre-commit callback failures/rejections must still roll back and follow
   the existing retry/rejection policy. Effects retain their independent
   at-least-once delivery behavior; do not introduce exactly-once claims.

Determine whether post-commit `Rejected` or `LostActivation` exceptions need
the same phase-aware handling rather than letting exception class override
the already-committed fact. Avoid rescuing and silently swallowing all errors.

## Validation

Test successful callbacks, failure before commit, failure after commit,
committed application/actor/message state, no replay or false dead letter,
accurate diagnostics, and the next message on the same actor. Cover caller
assistance and a real separate worker with a waiting caller. Use barriers/
pipes rather than timing sleeps, and verify the runtime's actual load path.

After the fix, temporarily revert only the fix and show that the regression
fails again for the original reason. Restore it and run the full core
`bundle exec rake` and dedicated-database PostgreSQL/MySQL tests using
`SOLID_OBJECTS_DATABASE_URL`. Never point the harness at application data.
Use Ruby 3.3.9 explicitly if the Homebrew launcher selects Ruby 4.

Run the sibling prototype again, changing only the known-bug assertion to the
documented new contract. Its ordinary transitions, concurrency negative
control, effect retries, and async transaction examples must remain valid.

Assess parity scope before editing JS: a Rails transaction callback surface
is Rails-only; a shared executor correctness change may need an equivalent
JS fix and the workspace parity workflow. Follow that distinction rather
than adding a Statesman port or reflexively editing both runtimes.

Update relevant correctness/error-boundary documentation and CHANGELOG.
Update roadmap/parity only as required by applicable repo/workspace rules.
Owned Ruby files must start with `# rbs_inline: enabled` and use `# @rbs`
annotations; no explanatory inline source comments. Put reasoning in docs
and the handoff.

## Explicitly deferred decisions

Preserving the caller's original observer, unsaved attributes, and ambient
`Current`, or making transition execution join an outer transaction, are
separate compatibility/product requirements. The existing-primitives
prototype does not establish a need for either. Do not implement them here.

String/symbol metadata normalization, extra transition schema fields, initial
transitions, custom machine factories, nested transitions, and failure-callback
compatibility belong to the standalone adapter's release work unless an
independent core regression demonstrates otherwise.

Finish with the cause, chosen post-commit semantics, changed files, actual
red/green and database results, parity assessment, and remaining restrictions.
Do not call the standalone gem fully compatible or released.
