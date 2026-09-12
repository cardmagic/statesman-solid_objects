# rbs_inline: enabled

module Statesman
  module SolidObjects
    class Adapter
      # @rbs @transition_class: untyped
      # @rbs @parent_model: untyped
      # @rbs @observer: untyped
      # @rbs @definition: Registration
      # @rbs @authorization_context: untyped

      attr_reader :transition_class, :parent_model

      # @rbs (untyped, untyped, untyped, ?Hash[Symbol, untyped]) -> void
      def initialize(transition_class, parent_model, observer, options = {})
        @transition_class = transition_class
        @parent_model = parent_model
        @observer = observer
        @definition = SolidObjects.registrations.fetch(options.fetch(:solid_objects_registration).to_s)
        raise ArgumentError, "transition class does not match registration" unless transition_class == @definition.transition_class

        @definition.actor_id(parent_model)
        @authorization_context = options[:authorization_context]
      end

      # @rbs (String | Symbol | nil, String | Symbol, ?Hash[untyped, untyped]) -> untyped
      def create(from, to, metadata = {})
        return execution.persist(@observer, from.to_s, to.to_s, metadata) if execution

        reference = Actor.ref(definition.actor_id(parent_model)).sync(authorization_context: @authorization_context)
        identity = { registration: definition.name, parent_id: parent_model.id.to_s }
        sort_key = if from.nil?
          reference.initialize_state(**identity)
        else
          reference.transition(**identity, to: to.to_s, metadata:)
        end
        definition.history(parent_model).find_by!(sort_key:)
      rescue ::SolidObjects::Rejected => rejection
        raise unless [ "transition_failed", "guard_failed" ].include?(rejection.code)

        from = rejection.details.fetch("from")
        to = rejection.details.fetch("to")
        raise Statesman::GuardFailedError.new(from, to, nil, parent_model) if rejection.code == "guard_failed"

        raise Statesman::TransitionFailedError.new(from, to)
      end

      # @rbs (?force_reload: bool) -> untyped
      def last(force_reload: false)
        authorize_read("last")
        transition_class.uncached { definition.history(parent_model).last }
      end

      # @rbs (?force_reload: bool) -> Array[untyped]
      def history(force_reload: false)
        authorize_read("history")
        transition_class.uncached { definition.history(parent_model).to_a }
      end

      # @rbs () -> nil
      def reset
        nil
      end

      private

      attr_reader :definition

      # @rbs () -> Integer
      def next_sort_key
        (last&.sort_key || 0) + 10
      end

      # @rbs () -> Execution?
      def execution
        current = Execution.current
        current if current&.matches?(definition, parent_model)
      end

      # @rbs (String) -> void
      def authorize_read(operation)
        return if execution

        allowed = ::SolidObjects.configuration.authorize_query.call(
          actor_type: Actor.actor_type,
          actor_id: definition.actor_id(parent_model),
          operation:,
          arguments: {},
          authorization_context: @authorization_context
        )
        raise ::SolidObjects::Unauthorized, "transition read is not authorized" unless allowed
      end
    end
  end
end
