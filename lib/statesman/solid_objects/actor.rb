# rbs_inline: enabled

module Statesman
  module SolidObjects
    class Actor < ::SolidObjects::Actor
      actor_type "statesman-transition"

      attribute :sort_keys, default: -> { {} }

      # @rbs (registration: String, parent_id: String, to: String, metadata: Hash[String, untyped]) -> Integer
      def transition(registration:, parent_id:, to:, metadata:)
        definition = SolidObjects.registrations.fetch(registration)
        parent = parent_for(definition, parent_id)
        from = definition.history(parent).last&.to_state || definition.machine_class.initial_state
        stage_transition(definition, parent, to, metadata, from:, operation: "transition")
      end

      # @rbs (registration: String, parent_id: String) -> Integer
      def initialize_state(registration:, parent_id:)
        definition = SolidObjects.registrations.fetch(registration)
        parent = parent_for(definition, parent_id)
        existing = definition.history(parent).first
        return existing.sort_key if existing

        stage_transition(definition, parent, definition.machine_class.initial_state, {}, from: "", operation: "initialize_state")
      end

      private

      # @rbs (Registration, String) -> untyped
      def parent_for(definition, parent_id)
        parent = definition.parent_class.find(parent_id)
        raise ArgumentError, "parent does not match actor identity" unless definition.actor_id(parent) == actor_id

        parent
      end

      # @rbs (Registration, untyped, String, Hash[String, untyped], from: String, operation: String) -> Integer
      def stage_transition(definition, parent, to, metadata, from:, operation:)
        registration = definition.name
        parent_id = parent.id.to_s

        counter = definition.association.to_s
        current_key = sort_keys.fetch(counter) { definition.history(parent).maximum(:sort_key) || 0 }
        sort_key = current_key + 10
        self.sort_keys = sort_keys.merge(counter => sort_key)
        commit_action(:statesman_transition, registration:, parent_id:, to:, metadata:, sort_key:, operation:)
        if definition.after_commit == :effect
          emit(:statesman_after_commit, registration:, parent_id:, sort_key:, from:)
        end
        sort_key
      end
    end
  end
end
