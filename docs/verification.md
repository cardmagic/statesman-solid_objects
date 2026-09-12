# Verification

September 12, 2026 continuation, after Solid Objects 0.14.6 was published.

The dependency lockfile now resolves released `solid_objects 0.14.6` and
`statesman 13.3.0` from RubyGems. No sibling core checkout is required for
runtime, tests, RBS, or Steep. Ruby is 3.3.9 and Active Record is 8.1.3.1.

## Database evidence

The final 41-scenario run passed with 217 assertions and zero failures, errors, or
skips on each database:

| Database | Elapsed |
| --- | ---: |
| SQLite | 3.94 s |
| PostgreSQL 18 | 7.04 s |
| MySQL 8.4 | 7.66 s |

The SQLite default task also passed Standard, RuboCop (17 files), RBS
generation/validation, and Steep. Steep uses the installed core's signatures
and its lenient diagnostic policy; Rails/Statesman boundaries still include
untyped values.

A package test included in that matrix builds the gem, installs it into a temporary gem
home, and starts an unbundled Ruby process outside the workspace. It verifies
that the installed adapter and released core load, without the repository's
load path. The standalone `rake build` task also produced the local 0.1.0 artifact.
The README authorization example was executed against the real adapter for
both initial and ordinary transitions, including keyword-argument normalization.

These are integration checks, not throughput measurements or a complete Rails
version matrix. See [compatibility](compatibility.md) for remaining boundaries.

## TDD evidence

Observed red/green failures during this continuation:

- Missing standalone gemspec -> valid package name/version/dependencies.
- Missing default require entrypoint -> successful gem loading.
- Stock schema -> MessageFailed while the old adapter tried writing from_state;
  removing that write and putting the source state in effect arguments fixed both modes.
- Public factory keyword rejected -> authorized registered-machine construction.
- Invalid callback mode accepted -> explicit configuration validation.
- Missing registration silently defaulted to orders -> required matching registration.
- Initial transition rejected as pending-to-pending -> distinct idempotent initialization command.
- Recursive before callback raised SystemStackError -> clear re-entry error and rollback.
- Application post-commit rejection became KeyError -> preserve unrecognized rejection codes.

The race negative control was repeated against the released dependencies:
temporarily replacing the worker's transition_to! with direct persistence made
both the single-use and guarded-self-transition tests fail with six successes.
Restoring validation made both pass again. The continuing suite also retains
the same stock Active Record comparison.

## Reproduce

With the correct Ruby environment:

```sh
bundle install
bundle exec rake
bundle exec rake build
```

On this workstation, the Homebrew bundle launcher can select the wrong Ruby.
The verified interpreter-pinned equivalent is:

```sh
mise exec ruby@3.3.9 -- ruby -S bundle install
mise exec ruby@3.3.9 -- ruby -rbundler/setup -S rake
```

Create disposable loopback-only databases, never application databases:

```sh
docker run --detach --name statesman-driver-pg-20260912 \
  --publish 127.0.0.1:55439:5432 \
  --env POSTGRES_HOST_AUTH_METHOD=trust --env POSTGRES_DB=statesman_driver \
  postgres:18-alpine
docker run --detach --name statesman-driver-mysql-20260912 \
  --publish 127.0.0.1:53309:3306 \
  --env MYSQL_ALLOW_EMPTY_PASSWORD=yes --env MYSQL_DATABASE=statesman_driver \
  mysql:8.4
```

Wait for initialization, then run:

```sh
SOLID_OBJECTS_DATABASE_URL=postgresql://postgres@127.0.0.1:55439/statesman_driver \
  mise exec ruby@3.3.9 -- ruby -rbundler/setup -S rake test
SOLID_OBJECTS_DATABASE_URL=mysql2://root@127.0.0.1:53309/statesman_driver \
  mise exec ruby@3.3.9 -- ruby -rbundler/setup -S rake test
```

External test databases must be empty before each run. The harness creates
the schema and resets its rows. It uses a pool of 20 because six racing callers
hold connections at a barrier. SQLite creates and removes its own temporary
database. Docker database fixtures can be removed and recreated after use.

At the end of this validation run, the repository was a local, unpublished
candidate. No core changes, JavaScript changes, remote repository creation,
commits, pushes, or releases were performed during that validation.
