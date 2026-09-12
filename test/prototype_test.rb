# rbs_inline: enabled

require "support/environment"
require "active_support/testing/autorun"
require "timeout"
require "open3"

class PrototypeTest < ActiveSupport::TestCase
  include SolidObjects::TestHelper

  setup do
    PrototypeCurrent.reset
    PrototypeEvent.delete_all
    PrototypeTransition.delete_all
    PrototypeOrder.delete_all
    load File.expand_path("support/boot.rb", __dir__)
    policy = lambda do |actor_type:, actor_id:, authorization_context:, **|
      identity = JSON.parse(actor_id)
      actor_type == "statesman-transition" && authorization_context == :test_principal &&
        identity.first == "PrototypeOrder" && PrototypeOrder.exists?(id: identity.last, tenant_id: 1)
    end
    SolidObjects.configuration.authorize_message = policy
    SolidObjects.configuration.authorize_query = policy
  end

  test "a reconstructed machine writes the transition and runs callbacks around the commit" do
    order = PrototypeOrder.create!
    machine = PrototypeMachine.new(order, transition_class: PrototypeTransition, association_name: :prototype_transitions,
      authorization_context: :test_principal, solid_objects_registration: "orders")

    assert machine.transition_to!(:approved, { "source" => "prototype" })

    assert_equal [ "before", "after", "after_commit" ], order.prototype_events.order(:id).pluck(:phase)
    assert_equal [ 0, 1, 1 ], order.prototype_events.order(:id).pluck(:history_size)
    assert_equal [ 1, 1, 0 ], order.prototype_events.order(:id).pluck(:transaction_depth)
    assert_equal 10, machine.last_transition.sort_key
    assert_equal({ "source" => "prototype" }, machine.last_transition.metadata)
    assert_equal "approved", machine.current_state
  end

  test "a registration constructs an authorized machine without repeating adapter options" do
    order = PrototypeOrder.create!
    registration = Statesman::SolidObjects.registrations.fetch("orders")

    machine = registration.machine(order, authorization_context: :test_principal)

    assert machine.transition_to!(:approved)
    assert_equal "approved", machine.current_state
  end

  test "registrations reject unsupported callback modes and unsaved parents" do
    assert_raises(ArgumentError) do
      Statesman::SolidObjects.register(:invalid, parent_class: PrototypeOrder, transition_class: PrototypeTransition,
        machine_class: PrototypeMachine, association: :prototype_transitions, after_commit: :typo)
    end
    registration = Statesman::SolidObjects.registrations.fetch("orders")
    assert_raises(ArgumentError) { registration.machine(PrototypeOrder.new, authorization_context: :test_principal) }
    assert_raises(ArgumentError) { registration.machine(PrototypeEvent.new, authorization_context: :test_principal) }
  end

  test "adapter initialization requires an explicit matching registration" do
    order = PrototypeOrder.create!
    assert_raises(KeyError) { Statesman::SolidObjects::Adapter.new(PrototypeTransition, order, nil) }
    assert_raises(ArgumentError) do
      Statesman::SolidObjects::Adapter.new(PrototypeSeparateTransition, order, nil, solid_objects_registration: "orders")
    end
  end

  test "initial transitions persist once then normal transitions continue their history" do
    %w[orders orders_effect].each do |name|
      order = PrototypeOrder.create!
      registration = Statesman::SolidObjects.registrations.fetch(name)
      machine = registration.machine(order, authorization_context: :test_principal, initial_transition: true)

      assert_equal [ "pending" ], machine.history.map(&:to_state)
      registration.machine(order, authorization_context: :test_principal, initial_transition: true)
      assert_equal 1, order.prototype_transitions.count
      assert machine.transition_to!(:approved)
      drain_solid_objects(roles: [ :effects ])
      assert_equal [ 10, 20 ], machine.history.map(&:sort_key)
      assert_equal [ "before", "after", "before", "after", "after_commit", "after_commit" ].sort,
        order.prototype_events.pluck(:phase).sort
    end
  end

  test "before and after callbacks cannot recursively reuse a transition write" do
    %w[before after].each do |phase|
      order = PrototypeOrder.create!(callback_failure: "nested_#{phase}")

      error = assert_raises(SolidObjects::MessageFailed) { machine_for(order).transition_to!(:approved) }

      assert_equal "ArgumentError", error.details.fetch("class")
      assert_match(/new actor message/, error.details.fetch("message"))
      assert_empty order.prototype_transitions
      assert_empty order.prototype_events
    end
  end

  test "the adapter exposes the six-method contract with ordered uncached history" do
    order = PrototypeOrder.create!
    machine = machine_for(order)
    adapter = Statesman::SolidObjects::Adapter.new(PrototypeTransition, order, machine,
      solid_objects_registration: "orders", authorization_context: :test_principal)

    assert_same PrototypeTransition, adapter.transition_class
    assert_same order, adapter.parent_model
    assert_nil adapter.last
    assert_empty adapter.history
    assert_equal 10, adapter.send(:next_sort_key)
    order.prototype_transitions.load
    first = adapter.create(:pending, :approved, { "source" => "contract" })
    assert_instance_of PrototypeTransition, first
    assert_equal({ "source" => "contract" }, first.metadata)
    assert_equal first, adapter.last(force_reload: true)
    assert_equal 20, adapter.send(:next_sort_key)
    second = adapter.create(:approved, :settled)
    assert_nil adapter.reset
    assert_equal [ first, second ], adapter.history(force_reload: true)
    assert_equal second, adapter.last
    assert_equal 30, adapter.send(:next_sort_key)
    assert_equal 2, adapter.history.length
  end

  test "installing the adapter does not replace default-deny policies" do
    defaults = SolidObjects::Configuration.new
    SolidObjects.configuration.authorize_message = defaults.authorize_message
    SolidObjects.configuration.authorize_query = defaults.authorize_query
    Statesman::SolidObjects.install
    order = PrototypeOrder.create!

    assert_raises(SolidObjects::Unauthorized) { machine_for(order).current_state }
    assert_raises(SolidObjects::Unauthorized) { enqueue(order, "approved") }
    assert_empty SolidObjects::Message.all
  end

  test "initialization requests share one persisted initial transition" do
    order = PrototypeOrder.create!
    registration = Statesman::SolidObjects.registrations.fetch("orders")
    reference = Statesman::SolidObjects::Actor.ref(registration.actor_id(order))
    6.times do
      reference.async(authorization_context: :test_principal).initialize_state(registration: "orders", parent_id: order.id.to_s)
    end

    drain_solid_objects(roles: [ :actors ])

    assert_equal [ "pending" ], order.prototype_transitions.pluck(:to_state)
    assert_equal 3, order.prototype_events.count
    assert_equal 6, SolidObjects::Message.where.not(completed_at: nil).count
    assert_equal({ "prototype_transitions" => 10 }, SolidObjects::Instance.sole.state.fetch("sort_keys"))
  end

  test "inline and emitted callbacks can read their authorized machine state" do
    %w[orders orders_effect].each do |registration|
      order = PrototypeOrder.create!(callback_failure: "read_state")

      assert machine_for(order, registration:).transition_to!(:approved)
      drain_solid_objects(roles: [ :effects ])

      assert_includes order.prototype_events.pluck(:phase), "observed_approved"
    end
  end

  test "both callback modes work with a stock transition table without from_state" do
    refute_includes PrototypeTransition.column_names, "from_state"
    %w[orders orders_effect].each do |registration|
      order = PrototypeOrder.create!
      assert machine_for(order, registration:).transition_to!(:approved)
      drain_solid_objects(roles: [ :effects ])

      assert_equal [ "before", "after", "after_commit" ], order.prototype_events.order(:id).pluck(:phase)
    end
  end

  test "six simultaneous bang transitions have one winner and five domain rejections" do
    order = PrototypeOrder.create!

    results = race(order, :transition_to!)

    assert_equal({ true => 1, Statesman::TransitionFailedError => 5 }, results.tally)
    assert_equal [ 10 ], order.prototype_transitions.pluck(:sort_key)
    assert_equal 3, order.prototype_events.count
  end

  test "six simultaneous nonbang transitions return one true and five false" do
    order = PrototypeOrder.create!

    assert_equal({ true => 1, false => 5 }, race(order, :transition_to).tally)
  end

  test "the same race with the stock Active Record adapter raises transition conflicts" do
    Statesman.configure { storage_adapter(Statesman::Adapters::ActiveRecord) }
    order = PrototypeOrder.create!

    results = race(order, :transition_to!)

    assert_equal({ true => 1, Statesman::TransitionConflictError => 5 }, results.tally)
    assert_equal [ 10 ], order.prototype_transitions.pluck(:sort_key)
  end

  test "emitted after-commit callbacks run after the transition returns" do
    Statesman::SolidObjects.register(:orders, parent_class: PrototypeOrder, transition_class: PrototypeTransition,
      machine_class: PrototypeMachine, association: :prototype_transitions, after_commit: :effect)
    order = PrototypeOrder.create!
    machine = machine_for(order)

    assert machine.transition_to!(:approved)
    assert_equal [ "before", "after" ], order.prototype_events.order(:id).pluck(:phase)
    assert_equal "approved", machine.current_state
    assert_equal 1, SolidObjects::Effect.count

    drain_solid_objects(roles: [ :effects ])

    assert_equal [ "before", "after", "after_commit" ], order.prototype_events.order(:id).pluck(:phase)
    assert_equal "completed", SolidObjects::Effect.sole.status
  end

  test "guarded self-transitions reload the guard inside the serialized commit" do
    order = PrototypeOrder.create!

    assert_equal({ true => 1, Statesman::GuardFailedError => 5 },
      race(order, :transition_to!, registration: "self_loop", to: :open).tally)
    assert_equal 0, order.reload.remaining
    assert_equal [ 10 ], order.prototype_transitions.pluck(:sort_key)
    assert_empty SolidObjects::DeadLetter.all
  end

  test "the caller observer and unsaved parent attributes are not reconstructed" do
    order = PrototypeOrder.create!
    order.label = "unsaved"
    machine = machine_for(order)

    assert machine.transition_to!(:approved)

    assert_nil machine.execution_count
    assert_equal [ "persisted" ] * 3, order.prototype_events.order(:id).pluck(:label)
    assert_equal "unsaved", order.label
  end

  test "a guard that only passes on unsaved caller state is rejected in the worker" do
    order = PrototypeOrder.create!(remaining: 0)
    order.remaining = 1
    machine = machine_for(order, registration: "self_loop")

    error = assert_raises(Statesman::GuardFailedError) { machine.transition_to!(:open) }

    assert_same order, error.object
    assert_nil error.callback
    assert_empty order.prototype_transitions
    assert_empty SolidObjects::DeadLetter.all
  end

  test "a before callback failure rolls back its database writes and actor state" do
    order = PrototypeOrder.create!(callback_failure: "before")

    error = assert_raises(SolidObjects::MessageFailed) { machine_for(order).transition_to!(:approved) }

    assert_equal "RuntimeError", error.details.fetch("class")
    assert_empty order.prototype_events
    assert_empty order.prototype_transitions
    assert_equal({}, SolidObjects::Instance.sole.state)
  end

  test "an after callback failure rolls back the transition and all callback writes" do
    order = PrototypeOrder.create!(callback_failure: "after")

    assert_raises(SolidObjects::MessageFailed) { machine_for(order).transition_to!(:approved) }

    assert_empty order.prototype_events
    assert_empty order.prototype_transitions
    assert_equal({}, SolidObjects::Instance.sole.state)
  end

  test "an inline after-commit exception retains its original diagnostics after persistence" do
    order = PrototypeOrder.create!(callback_failure: "after_commit")

    error = assert_raises(RuntimeError) { machine_for(order).transition_to!(:approved) }

    assert_equal "failed after_commit", error.message
    assert_equal [ "approved" ], order.prototype_transitions.pluck(:to_state)
    assert SolidObjects::Message.sole.completed?
    assert_nil SolidObjects::Message.sole.error
    order.update!(callback_failure: nil)
    assert machine_for(order).transition_to!(:settled)
    assert_equal [ 10, 20 ], order.prototype_transitions.order(:sort_key).pluck(:sort_key)
    assert_empty SolidObjects::DeadLetter.all
  end

  test "application rejections raised after commit are not mistaken for Statesman validation failures" do
    order = PrototypeOrder.create!(callback_failure: "reject_after_commit")

    error = assert_raises(SolidObjects::Rejected) { machine_for(order).transition_to!(:approved) }

    assert_equal "application_callback", error.code
    assert_equal [ "approved" ], order.prototype_transitions.pluck(:to_state)
    assert SolidObjects::Message.sole.completed?
    assert_empty SolidObjects::DeadLetter.all
  end

  test "an emitted callback retries independently and can repeat completed side effects" do
    SolidObjects.configuration.max_attempts = 2
    order = PrototypeOrder.create!(callback_failure: "after_commit")
    machine = machine_for(order, registration: "orders_effect")
    assert machine.transition_to!(:approved)
    effect = SolidObjects::Effect.sole
    executor = SolidObjects::EffectExecutor.new

    refute executor.run_once
    assert_equal "pending", effect.reload.status
    assert_equal 1, effect.attempt_count
    assert_equal "approved", machine.current_state
    assert_equal 1, order.prototype_events.where(phase: "after_commit").count
    order.update!(callback_failure: nil)

    assert executor.run_once
    assert_equal "completed", effect.reload.status
    assert_equal 2, effect.attempt_count
    assert_equal 2, order.prototype_events.where(phase: "after_commit").count
    assert_equal [ 10 ], order.prototype_transitions.pluck(:sort_key)
  ensure
    executor&.stop
  end

  test "history and Active Record state scopes remain compatible" do
    order = PrototypeOrder.create!
    machine = machine_for(order)
    machine.transition_to!(:approved)
    machine.transition_to!(:settled)
    machine.reset

    assert_equal [ 10, 20 ], machine.history.map(&:sort_key)
    assert_equal [ nil, true ], machine.history.map(&:most_recent)
    assert_equal [ order.id ], PrototypeOrder.in_state(:settled).pluck(:id)
    assert_empty PrototypeOrder.in_state(:approved)
    assert_equal "settled", machine.current_state(force_reload: true)
  end

  test "registered machines using the same transition association share its sort counter" do
    order = PrototypeOrder.create!
    machine_for(order).transition_to!(:approved)
    machine_for(order, registration: "orders_effect").transition_to!(:settled)

    assert_equal({ "prototype_transitions" => 20 }, SolidObjects::Instance.sole.state.fetch("sort_keys"))
  end

  test "a separate transition connection pool is rejected before any work is enqueued" do
    PrototypeSeparateTransition.establish_connection(ActiveRecord::Base.connection_db_config.configuration_hash)

    error = assert_raises(ArgumentError) do
      Statesman::SolidObjects.register(:separate, parent_class: PrototypeOrder, transition_class: PrototypeSeparateTransition,
        machine_class: PrototypeMachine, association: :prototype_transitions)
    end

    assert_match(/same connection pool/, error.message)
    assert_empty SolidObjects::Message.all
  ensure
    PrototypeSeparateTransition.remove_connection
  end

  test "new workers reconstruct registered machines and continue ordered history" do
    order = PrototypeOrder.create!
    first_process = in_worker do
      enqueue(order, "approved")
    end
    second_process = in_worker do
      enqueue(order, "settled")
    end

    refute_equal Process.pid, first_process
    refute_equal first_process, second_process
    assert_equal [ 10, 20 ], machine_for(order).history.map(&:sort_key)
    assert_equal [ first_process ] * 3 + [ second_process ] * 3,
      order.prototype_events.order(:id).pluck(:executor_process)
  end

  test "request-local context survives caller assistance but is absent in a fresh worker" do
    PrototypeCurrent.tag = "request-only"
    local_order = PrototypeOrder.create!
    remote_order = PrototypeOrder.create!
    machine_for(local_order).transition_to!(:approved)

    in_worker { enqueue(remote_order, "approved") }

    assert_equal [ "request-only" ] * 3, local_order.prototype_events.order(:id).pluck(:request_tag)
    assert_equal [ nil ] * 3, remote_order.prototype_events.order(:id).pluck(:request_tag)
  ensure
    PrototypeCurrent.reset
  end

  test "guards expecting symbol metadata keys fail after JSON normalizes the payload" do
    order = PrototypeOrder.create!
    machine = machine_for(order, registration: "metadata")

    error = assert_raises(SolidObjects::MessageFailed) { machine.transition_to!(:approved, { allowed: true }) }

    assert_equal "KeyError", error.details.fetch("class")
    assert_empty order.prototype_transitions
  end

  test "an emitted callback can observe later committed transitions" do
    order = PrototypeOrder.create!
    machine = machine_for(order, registration: "orders_effect")
    machine.transition_to!(:approved)
    machine.transition_to!(:settled)

    drain_solid_objects(roles: [ :effects ])

    assert_equal [ 2, 2 ], order.prototype_events.where(phase: "after_commit").order(:id).pluck(:history_size)
  end

  test "an emitted callback cannot write another transition through the commit-only path" do
    order = PrototypeOrder.create!(callback_failure: "nested")
    machine_for(order, registration: "orders_effect").transition_to!(:approved)

    drain_solid_objects(roles: [ :effects ])

    assert_equal "ArgumentError", SolidObjects::Effect.sole.error.fetch("class")
    assert_equal [ true ], order.prototype_transitions.pluck(:most_recent)
    assert_equal [ "approved" ], order.prototype_transitions.pluck(:to_state)
  end

  test "a fresh effect worker delivers callbacks from durable rows" do
    order = PrototypeOrder.create!
    machine_for(order, registration: "orders_effect").transition_to!(:approved)

    worker_process = in_worker(role: "effects") { nil }

    assert_equal worker_process, order.prototype_events.find_by!(phase: "after_commit").executor_process
    assert_equal "completed", SolidObjects::Effect.sole.status
  end

  test "sync inside an application transaction is rejected before enqueue" do
    order = PrototypeOrder.create!

    ActiveRecord::Base.transaction do
      assert_raises(SolidObjects::SyncInsideTransaction) { machine_for(order).transition_to!(:approved) }
    end

    assert_empty SolidObjects::Message.all
    assert_empty order.prototype_transitions
  end

  test "async enqueue rolls back with the application transaction" do
    order = PrototypeOrder.create!

    ActiveRecord::Base.transaction do
      order.update!(label: "rolled back")
      enqueue(order, "approved")
      raise ActiveRecord::Rollback
    end

    assert_equal "persisted", order.reload.label
    assert_empty SolidObjects::Message.all
    assert_empty SolidObjects::Instance.all
  end

  test "async enqueue commits with application writes and transitions afterward" do
    order = PrototypeOrder.create!

    ActiveRecord::Base.transaction do
      order.update!(label: "committed")
      enqueue(order, "approved")
      assert_empty order.prototype_transitions
    end
    drain_solid_objects(roles: [ :actors ])

    assert_equal [ "committed" ] * 3, order.prototype_events.order(:id).pluck(:label)
    assert_equal "approved", machine_for(order).current_state
  end

  test "a later async transition failure cannot roll back the application transaction" do
    order = PrototypeOrder.create!(callback_failure: "after")
    ActiveRecord::Base.transaction do
      order.update!(label: "already committed")
      enqueue(order, "approved")
    end

    drain_solid_objects(roles: [ :actors ])

    assert_equal "already committed", order.reload.label
    assert_empty order.prototype_transitions
    assert SolidObjects::Message.sole.dead?
  end

  test "a missing principal cannot read or transition even a known parent" do
    order = PrototypeOrder.create!
    machine = PrototypeMachine.new(order, transition_class: PrototypeTransition, solid_objects_registration: "orders")

    assert_raises(SolidObjects::Unauthorized) { machine.current_state }
    definition = Statesman::SolidObjects.registrations.fetch("orders")
    assert_raises(SolidObjects::Unauthorized) do
      Statesman::SolidObjects::Actor.ref(definition.actor_id(order)).transition(
        registration: "orders", parent_id: order.id.to_s, to: "approved", metadata: {}
      )
    end
    assert_empty SolidObjects::Instance.all
  end

  test "public reads and writes deny missing or wrong-tenant principals" do
    order = PrototypeOrder.create!(tenant_id: 2)

    assert_raises(SolidObjects::Unauthorized) { machine_for(order).current_state }
    assert_raises(SolidObjects::Unauthorized) { enqueue(order, "approved") }
    assert_empty SolidObjects::Instance.all
  end

  private

  # @rbs (PrototypeOrder, ?registration: String) -> untyped
  def machine_for(order, registration: "orders")
    definition = Statesman::SolidObjects.registrations.fetch(registration)
    definition.machine_class.new(order, transition_class: PrototypeTransition, association_name: :prototype_transitions,
      authorization_context: :test_principal, solid_objects_registration: registration)
  end

  # @rbs (PrototypeOrder, Symbol, ?registration: String, ?to: Symbol) -> Array[untyped]
  def race(order, method, registration: "orders", to: :approved)
    arrived = Queue.new
    release = Queue.new
    threads = Array.new(6) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          Thread.current[:prototype_barrier] = { arrived:, release: }
          machine = machine_for(PrototypeOrder.find(order.id), registration:)
          machine.public_send(method, to)
        rescue => error
          error.class
        ensure
          Thread.current[:prototype_barrier] = nil
        end
      end
    end
    Timeout.timeout(15) { 6.times { arrived.pop } }
    6.times { release << true }
    Timeout.timeout(30) { threads.map(&:value) }
  ensure
    6.times { release << true } if release
    threads&.each { |thread| thread.join(1) }
  end

  # @rbs (PrototypeOrder, String) -> untyped
  def enqueue(order, to)
    definition = Statesman::SolidObjects.registrations.fetch("orders")
    Statesman::SolidObjects::Actor.ref(definition.actor_id(order)).async(authorization_context: :test_principal).transition(
      registration: "orders", parent_id: order.id.to_s, to:, metadata: {}
    )
  end

  # @rbs (?role: String) { () -> untyped } -> Integer
  def in_worker(role: "actors")
    result = nil
    Open3.popen3({ "PROTOTYPE_WORKER" => "1" }, RbConfig.ruby, "test/support/worker.rb", role) do |input, output, errors, process|
      diagnostics = Thread.new { errors.read }
      assert_equal "ready\n", Timeout.timeout(15) { output.gets }
      yield
      input.puts("run")
      input.close
      result = JSON.parse(Timeout.timeout(15) { output.gets })
      assert Timeout.timeout(15) { process.value }.success?, diagnostics.value
    end
    result.fetch("process")
  end
end
