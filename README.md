# statesman-solid_objects

[![CI](https://github.com/cardmagic/statesman-solid_objects/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/cardmagic/statesman-solid_objects/actions/workflows/ci.yml)

**Six concurrent transition attempts: one success, five domain rejections,
zero transition conflicts.** The same synchronized race against Statesman's
Active Record adapter produces one success and five `TransitionConflictError`s.

A Rails-only Statesman storage adapter using Solid Objects mailboxes and
transactional Active Record writes. Requires **Ruby 3.3+**, **Solid Objects
0.14.6+**, and Statesman 13.3. Machines are reconstructed from boot
registrations and persisted parents; this is not a drop-in replacement for
every Statesman callback pattern.

Version **[0.1.0](https://rubygems.org/gems/statesman-solid_objects/versions/0.1.0)**.
See [compatibility](docs/compatibility.md),
[the seven design decisions](docs/design.md), and
[verification](docs/verification.md).

**46 tests and 259 assertions pass on SQLite, PostgreSQL, and MySQL**, with
zero skips, including the tag-release gates. The full lint/type-check pipeline
and isolated gem installation also pass.

## Install

Add the gem to your Rails application's Gemfile:

```ruby
gem "statesman-solid_objects", "~> 0.1.0"
```

Then run `bundle install`.

Install Solid Objects' tables using its Rails installation instructions. Keep
your Statesman transition model and table: parent foreign key, `to_state`,
`sort_key`, `metadata`, `most_recent`, and timestamps. No `from_state` column
or adapter migration is required. The tested schema uses native JSON metadata,
nullable `most_recent`, and full unique indexes on parent/sort key and
parent/most-recent. All participating models must share the same connection
pool as `ActiveRecord::Base` and Solid Objects.

## Configure

Register the machine in every web and worker process. Use Rails' prepare hook
so registrations refresh when application classes reload:

```ruby
Rails.application.config.to_prepare do
  Statesman::SolidObjects.install
  Statesman::SolidObjects.register(
    :orders,
    parent_class: Order,
    transition_class: OrderTransition,
    machine_class: OrderStateMachine,
    association: :order_transitions,
    after_commit: :inline
  )

  Statesman.configure do
    storage_adapter Statesman::SolidObjects::Adapter
  end
end
```

`install` already selects the adapter; the explicit Statesman block shows the
standard configuration seam. Registration requires a normal Statesman
`(parent, options)` constructor. No request-specific objects are registered.

## Authorize explicitly

Installation keeps Solid Objects' default-deny policies. Supply a trusted
server-side principal and policies for both messages and direct history reads.
This example authorizes tenant members for the single `orders` registration;
add application-specific roles and target-state permissions as needed:

```ruby
policy = lambda do |actor_type:, actor_id:, operation:, arguments:, authorization_context:, **|
  next false unless authorization_context
  next false unless actor_type == "statesman-transition"

  identity = JSON.parse(actor_id)
  next false unless identity.is_a?(Array) && identity.length == 2
  next false unless identity.first == Order.base_class.name

  arguments = arguments.stringify_keys
  case operation.to_s
  when "transition", "initialize_state"
    next false unless arguments["registration"] == "orders"
    next false unless arguments["parent_id"].to_s == identity.last
  when "last", "history"
  else
    next false
  end

  Order.exists?(id: identity.last, tenant_id: authorization_context.tenant_id)
rescue JSON::ParserError
  false
end

SolidObjects.configure do |configuration|
  configuration.authorize_message = policy
  configuration.authorize_query = policy
end
```

Policies authorize admission, not automatic permission rechecking in a future
worker. Cross-record `ActiveRecordQueries` scopes still require the
application's normal tenant scoping.

## Transition

```ruby
registration = Statesman::SolidObjects.registrations.fetch("orders")
machine = registration.machine(order, authorization_context: current_user)

machine.transition_to!(:approved, { "source" => "checkout" })
machine.current_state
machine.history
```

A failed bang transition raises `TransitionFailedError` or `GuardFailedError`;
the non-bang method returns `false`. Guards run again inside the serialized
commit action and must be pure/repeatable. Use persisted data and string-keyed
JSON metadata, not unsaved attributes or request-local `Current` values.

To persist the initial transition, pass `initial_transition: true` to
`registration.machine`. Repeated initialization requests retain one initial
row; subsequent transitions continue its +10 history.

The inline callback mode runs before/after observers inside the transaction
and after-commit observers after SQL commit. The 0.14.6 core fix preserves an
original after-commit exception without failing an already-completed turn.

Choose `after_commit: :effect` during registration for durable, delayed
callback delivery. Effects may repeat and observe later state; handlers must
be idempotent, and referenced transition rows must remain available.

Synchronous transitions cannot join an open application transaction. For
atomic acceptance with application writes, enqueue asynchronously:

```ruby
Order.transaction do
  order.update!(label: "submitted")
  Statesman::SolidObjects::Actor.ref(registration.actor_id(order))
    .async(authorization_context: current_user)
    .transition(registration: "orders", parent_id: order.id.to_s,
      to: "approved", metadata: { "source" => "checkout" })
end
```

Execution happens later and cannot roll back already committed caller writes.
Callbacks must not synchronously nest another transition; enqueue a separate
authorized message instead. Every transition writer for a parent must use its
actor.

## Development

To use the development version in a Rails application, install from GitHub:

```ruby
gem "statesman-solid_objects", github: "cardmagic/statesman-solid_objects", branch: "main"
```

Or reference a local checkout:

```ruby
gem "statesman-solid_objects", path: "../statesman-solid-objects"
```

From this repository, install dependencies, run checks, and build the gem:

```sh
bundle install
bundle exec rake
bundle exec rake build
gem install ./pkg/statesman-solid_objects-0.1.0.gem
```

The development bundle uses published dependencies, not sibling checkouts.

`bundle exec rake` runs Minitest, Standard, RuboCop, RBS, and Steep.
SQLite gets a fresh temporary database. For PostgreSQL/MySQL, use a dedicated,
empty database through `SOLID_OBJECTS_DATABASE_URL`; never use application data.
See [exact commands and results](docs/verification.md).

On this workstation, pinning the Ruby interpreter avoids a Homebrew launcher
mismatch:

```sh
mise exec ruby@3.3.9 -- ruby -S bundle install
mise exec ruby@3.3.9 -- ruby -rbundler/setup -S rake
```

`SOLID_OBJECTS_PATH` is an optional development override. It is unset during
release-dependency verification.

## Releases

Pushing a new matching version tag runs all CI checks, publishes
the gem through RubyGems trusted publishing, and creates a GitHub Release.
Ordinary commits do not publish. Version
[0.1.0](https://github.com/cardmagic/statesman-solid_objects/releases/tag/v0.1.0)
was released through this pipeline. See [release steps](docs/releases.md).
