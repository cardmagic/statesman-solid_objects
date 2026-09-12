# Findings: what actually needs to change?

Historical investigation from September 11. Core 0.14.6 subsequently fixed the
post-commit bug, and the adapter now uses published dependencies without the
extra transition column. See [current compatibility](compatibility.md) and
[current verification](verification.md); the counts and limitations below
describe the original prototype, not the current release candidate.

Measured on September 11, 2026. **Existing primitives support a useful
Statesman integration. A caller-bound execution API and synchronous joining
of application transactions are not prerequisites.**

This corrects the earlier observer-transport conclusion. Original Ruby object
identity cannot cross a durable JSON message boundary, but registered machine
classes and persisted parent records can reconstruct the required behavior.
That distinction is the basis of this prototype.

## Concurrency result

Six threads hold separate Active Record connections. A queue barrier stops
them after they have read the original state and entered caller-side guard
validation, then releases all six. These are real Statesman calls, not mocked
adapter calls or sequential requests.

| Scenario | Successes | Other outcomes |
| --- | ---: | --- |
| Prototype, bang single-use transition | 1 | 5 `TransitionFailedError` |
| Prototype, non-bang single-use transition | 1 | 5 `false` |
| Prototype, guarded self-transition | 1 | 5 `GuardFailedError` |
| Stock Active Record adapter, same single-use race | 1 | 5 `TransitionConflictError` |

The guarded self-transition consumes one persisted unit. It demonstrates why
checking only the source state would be insufficient.

The actor stages a commit action, and that action reconstructs the machine
and repeats validation before writing. Statesman also validates before
calling the storage adapter, so merely serializing adapter inserts would
leave stale caller decisions intact. See upstream
[`Machine#transition_to!`](https://github.com/gocardless/statesman/blob/3a7e9b7a69a6d627e8e76e84e5c59cd0827755c8/lib/statesman/machine.rb)
and the [Active Record adapter](https://github.com/gocardless/statesman/blob/3a7e9b7a69a6d627e8e76e84e5c59cd0827755c8/lib/statesman/adapters/active_record.rb).

Negative control: temporarily replacing the worker's `transition_to!` call
with a direct persistence call made **both concurrency tests fail with six
successes**. The authoritative validation was then restored. This test proves
the particular concurrency guarantee, not universal absence of SQL errors or
conflicts when application code bypasses the actor.

## Restrictions that matter

| Capability or restriction | Observed behavior | Practical significance |
| --- | --- | --- |
| Registered machine reconstruction | Works in fresh actor/effect processes booted before enqueue | Existing primitives suffice; no per-request closure registry |
| Before/after database callbacks | Run around the row write inside the fenced transaction; failures roll everything back | Suitable for bounded same-pool database work |
| Inline after-commit timing | Runs after commit; transaction depth is zero | Existing Rails callback registration is enough for timing |
| Inline after-commit error | Originally became `LostActivation` despite successful persistence; the local core fix exposes the original `RuntimeError` | Persistence remains committed; report the callback failure in the executing process |
| Emitted callbacks | Deferred, retryable, can duplicate and observe later history | Use for idempotent eventual work, not identical inline semantics |
| Application transactions | Async enqueue commits/rolls back with application writes; sync rejects before enqueue | Existing async API solves atomic acceptance, not atomic execution |
| Original observer and unsaved parent | Worker uses new objects and persisted attributes | Material if callbacks depend on instance identity or unsaved data |
| Request-local `Current` | Visible with caller assistance, absent in a fresh worker | Pass explicit JSON data or persist context; local success can mislead |
| Guard evaluation | Caller and worker both evaluate guards | Guards must be pure/repeatable; worker's persisted view is authoritative |
| Metadata | Symbol keys become strings through JSON | Normalize at the adapter/app boundary; not a reason for arbitrary Ruby serialization |
| Callback errors before commit | Surface as `SolidObjects::MessageFailed` with original class in details | Exception identity changes; application retry handling needs review |
| Guard error details | Error retains caller parent but not original guard callback object | Class-level compatibility, not full exception-object identity |
| Connection pools | Registration rejects a different pool before enqueue | Same URL through separate pools is not sufficient |
| Nested callback transitions | Emitted callback cannot reuse the commit-only write path | Requires a new authorized actor message; nesting is not drop-in |
| History and state scopes | Sorted rows, +10 keys, most-recent flags and `in_state` work after restart | Preserve the useful Rails query surface |

An async command that fails later does **not** roll back application writes
that already committed with its enqueue. Likewise, effects cannot make remote
side effects part of a SQL rollback. These are different product contracts,
not missing event APIs.

The callback retry test deliberately writes an event and then raises: the
event is written twice across two effect attempts, while the transition row
is written once. This is a deterministic demonstration of duplicate delivery,
not a process-crash experiment.

## The demonstrated core bug

The original inline callback characterization raised
`RuntimeError, "failed after_commit"` after SQL commit. Unfixed core then did
the following:

1. `Executor#complete` has already saved actor state, transition rows, and
   message completion, and deleted the claimed-message row.
2. The Rails after-commit callback raises while the transaction method returns.
3. `Executor#call` catches the error as though the actor turn had failed,
   restores its old in-memory snapshot, and calls `fail_message`.
4. `matching_claim!` cannot find the already-deleted claim and raises
   `LostActivation, "message claim changed"`.

The test observes a completed message with no message error, the committed
transition, no dead letter, and a successful subsequent transition. It does
**not** demonstrate durable-state corruption. It does demonstrate misleading
failure classification and lost top-level callback diagnostics.

Reproduction in the prototype:

```sh
mise exec ruby@3.3.9 -- ruby -rbundler/setup -Itest test/prototype_test.rb \
  --include /inline_after.commit_exception/
```

The local core fix was developed against an independent failing Minitest
regression using Active Record callbacks without Statesman. The prototype
test now expects the original `RuntimeError, "failed after_commit"`, retaining
its persistence and subsequent-transition assertions. A separate waiting
caller may receive the completed result before a worker callback fails; the
error is exposed in the executing process without rewriting message history.
The [fresh-session prompt](core-follow-up-prompt.md) records the original scope.

## What is not claimed

- This does not pass the full upstream adapter contract. Upstream
  [shared examples](https://github.com/gocardless/statesman/blob/3a7e9b7a69a6d627e8e76e84e5c59cd0827755c8/spec/statesman/adapters/shared_examples.rb)
  expect the supplied observer itself to receive callbacks and permit repeated
  raw `create(:x, :y)` calls. This prototype reconstructs the machine and
  validates commands. It exposes all six requested methods but does not run
  those RSpec examples unchanged.
- Initial transition creation, arbitrary custom machine constructors,
  failure-callback cardinality/side effects, nested before/after transitions,
  non-null/partial-index schema variants, multiple Rails versions, composite
  keys, and sharding are not certified.
- Stock transition tables do not necessarily contain the prototype's extra
  `from_state` column. Removing that schema requirement or shipping a migration
  is adapter release work. Boot registration validation and a public factory/
  async helper also need release polish.
- The code assumes one actor owns every transition writer for a parent.
  Guarded application data changed by other writers still needs appropriate
  application-level coordination.
- Fresh-process tests use real `SolidObjects::Worker` and `EffectExecutor`
  instances. They do not exercise the supervisor CLI, host Rails autoloading,
  abrupt worker death, stale-lease takeover, deployment upgrades, production
  throughput, or multi-tenant revocation after enqueue.
- Steep checks the library with the same lenient diagnostic policy used by
  core and shared framework signatures. Numerous Rails/Statesman boundaries
  remain `untyped`; a green type check is not complete static verification.
- No gem publication, release, deployment, or upstream PR. The subsequent core
  fix and JS parity documentation remain local and uncommitted.

## Verification

The original characterization matrix, before the core fix:

| Database | Tests | Assertions | Failures / errors / skips | Elapsed |
| --- | ---: | ---: | --- | ---: |
| SQLite | 28 | 136 | 0 / 0 / 0 | 3.21 s |
| PostgreSQL 18 container | 28 | 136 | 0 / 0 / 0 | 6.03 s |
| MySQL 8.4 container | 28 | 136 | 0 / 0 / 0 | 6.32 s |

These are single final matrix runs, not a load benchmark. The SQLite default
task additionally passed Standard, RuboCop (13 files), RBS generation/
validation, and Steep. RBS reports zero generated files when existing
signatures already match its output.

Runtime: Ruby 3.3.9, Active Record 8.1.3.1, Solid Objects 0.14.5 at
`e7b7ab7634cd2980de277fcfa9217d93c9c3aa52`, and Statesman 13.3.0 at
`3a7e9b7a69a6d627e8e76e84e5c59cd0827755c8`. Dependencies are pinned in
`Gemfile.lock`. Commands are in the [README](../README.md).

The disposable database containers were removed after verification. To create
equivalent local-only test services again (no production credentials):

```sh
docker run --detach --name statesman-prototype-pg-20260911 \
  --publish 127.0.0.1:55439:5432 \
  --env POSTGRES_HOST_AUTH_METHOD=trust --env POSTGRES_DB=statesman_prototype \
  postgres:18-alpine
docker run --detach --name statesman-prototype-mysql-20260911 \
  --publish 127.0.0.1:53309:3306 \
  --env MYSQL_ALLOW_EMPTY_PASSWORD=yes --env MYSQL_DATABASE=statesman_prototype \
  mysql:8.4
```

Wait for each database to finish initialization before running its suite.
The connection pool is explicitly 20 because six callers wait at a barrier
while holding separate connections; the default pool of five cannot satisfy
that test's setup. These unauthenticated containers are disposable local
fixtures, not deployment recommendations.

The September 12 core-fix follow-up reran the prototype against the locally
edited core on Ruby 3.3.9 and Active Record 8.1.3.1: SQLite, PostgreSQL 18,
and MySQL 8.4 each passed 28 tests and 136 assertions with no failures, errors,
or skips. The SQLite default pipeline also passed Standard, RuboCop, RBS, and
Steep. The inline callback test now asserts the original `RuntimeError`;
its committed-history and subsequent-transition assertions are unchanged.

TDD began with the normal-transition test failing on the unimplemented
adapter. Subsequent red/green tests drove effect mode, connection-pool
validation, shared association counters, authorized callback reads, and the
nested-write boundary. The deliberate validation-removal experiment supplied
the final negative control.

The older [observer-boundary probe](../experiments/observer_boundary_probe.rb)
remains historical evidence of what cannot be transported, not a release gate
or proof that reconstruction is impossible. It is excluded from the default
suite and depends on core's internal test harness.
