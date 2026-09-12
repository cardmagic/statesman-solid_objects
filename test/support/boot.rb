# rbs_inline: enabled

Statesman::SolidObjects.install
Statesman::SolidObjects.register(:orders, parent_class: PrototypeOrder, transition_class: PrototypeTransition,
  machine_class: PrototypeMachine, association: :prototype_transitions)
Statesman::SolidObjects.register(:orders_effect, parent_class: PrototypeOrder, transition_class: PrototypeTransition,
  machine_class: PrototypeMachine, association: :prototype_transitions, after_commit: :effect)
Statesman::SolidObjects.register(:self_loop, parent_class: PrototypeOrder, transition_class: PrototypeTransition,
  machine_class: PrototypeSelfLoopMachine, association: :prototype_transitions)
Statesman::SolidObjects.register(:metadata, parent_class: PrototypeOrder, transition_class: PrototypeTransition,
  machine_class: PrototypeMetadataMachine, association: :prototype_transitions)
# @rbs configuration: SolidObjects::Configuration
configuration = SolidObjects.configuration
configuration.max_attempts = 1
configuration.retry_delay = ->(_attempt) { 0.0 }
configuration.logger = Logger.new(File::NULL)
