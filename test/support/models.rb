# rbs_inline: enabled

class PrototypeCurrent < ActiveSupport::CurrentAttributes
  attribute :tag
end

class PrototypeOrder < ActiveRecord::Base
  has_many :prototype_transitions
  has_many :prototype_events

  # @rbs (String, untyped) -> void
  def record_phase(phase, transition)
    prototype_events.create!(
      phase:,
      history_size: prototype_transitions.count,
      transaction_depth: self.class.connection.open_transactions,
      label:,
      request_tag: PrototypeCurrent.tag,
      executor_process: Process.pid
    )
    raise "failed #{phase}" if callback_failure == phase
    if phase == "after_commit" && callback_failure == "reject_after_commit"
      raise SolidObjects::Rejected.new(code: "application_callback", message: "callback rejected")
    end
    if callback_failure == "nested_#{phase}"
      target = (phase == "before") ? :approved : :settled
      Statesman::SolidObjects.registrations.fetch("orders").machine(self).transition_to!(target)
    end
    if phase == "after_commit" && callback_failure == "nested"
      Statesman::SolidObjects.registrations.fetch("orders_effect").machine(self).transition_to!(:settled)
    end
  end
end

class PrototypeTransition < ActiveRecord::Base
  belongs_to :prototype_order
end

class PrototypeEvent < ActiveRecord::Base
end

class PrototypeSeparateTransition < PrototypeTransition
end

class PrototypeMachine
  include Statesman::Machine

  state :pending, initial: true
  state :approved
  state :settled
  transition from: :pending, to: :approved
  transition from: :approved, to: :settled

  guard_transition do
    barrier = Thread.current[:prototype_barrier]
    if barrier && !Statesman::SolidObjects::Execution.current
      barrier.fetch(:arrived) << true
      barrier.fetch(:release).pop
    end
    true
  end

  before_transition { |order, transition| order.record_phase("before", transition) }
  after_transition { |order, transition| order.record_phase("after", transition) }
  after_transition(after_commit: true) { |order, transition| order.record_phase("after_commit", transition) }

  # @rbs @execution_count: Integer?

  attr_reader :execution_count

  # @rbs (Symbol, String?, String, untyped) -> untyped
  def execute(phase, from, to, transition)
    @execution_count = (@execution_count || 0) + 1
    if phase == :after_commit && transition.prototype_order.callback_failure == "read_state"
      transition.prototype_order.record_phase("observed_#{current_state}", transition)
    end
    super
  end
end

class PrototypeSelfLoopMachine
  include Statesman::Machine

  state :open, initial: true
  transition from: :open, to: :open

  guard_transition do |order|
    barrier = Thread.current[:prototype_barrier]
    if barrier && !Statesman::SolidObjects::Execution.current
      barrier.fetch(:arrived) << true
      barrier.fetch(:release).pop
    end
    order.remaining.positive?
  end
  after_transition { |order| order.update!(remaining: order.remaining - 1) }
end

class PrototypeMetadataMachine
  include Statesman::Machine

  state :pending, initial: true
  state :approved
  transition from: :pending, to: :approved

  guard_transition { |_order, _transition, metadata| metadata.fetch(:allowed) }
end

PrototypeOrder.include Statesman::Adapters::ActiveRecordQueries[
  transition_class: PrototypeTransition,
  initial_state: :pending,
  transition_name: :prototype_transitions
]
