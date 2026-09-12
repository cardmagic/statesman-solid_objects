# rbs_inline: enabled

module Statesman
  module SolidObjects
    class Registration
      # @rbs @name: String
      # @rbs @parent_class: untyped
      # @rbs @transition_class: untyped
      # @rbs @machine_class: untyped
      # @rbs @association: Symbol
      # @rbs @after_commit: Symbol

      attr_reader :name, :parent_class, :transition_class, :machine_class, :association, :after_commit

      # @rbs (name: String, parent_class: untyped, transition_class: untyped, machine_class: untyped, association: Symbol, ?after_commit: Symbol) -> void
      def initialize(name:, parent_class:, transition_class:, machine_class:, association:, after_commit: :inline)
        raise ArgumentError, "after_commit must be :inline or :effect" unless [ :inline, :effect ].include?(after_commit)

        @name = name
        @parent_class = parent_class
        @transition_class = transition_class
        @machine_class = machine_class
        @association = association
        @after_commit = after_commit
        pool = ActiveRecord::Base.connection_pool
        unless [ parent_class, transition_class, ::SolidObjects::Record ].all? { |model| model.connection_pool.equal?(pool) }
          raise ArgumentError, "parent, transition, and actor models must use the same connection pool"
        end
        freeze
      end

      # @rbs (untyped) -> String
      def actor_id(parent)
        unless parent.is_a?(parent_class) && parent.persisted?
          raise ArgumentError, "parent must be a persisted #{parent_class.name}"
        end
        JSON.generate([ parent_class.base_class.name, parent.id.to_s ])
      end

      # @rbs (untyped) -> untyped
      def history(parent)
        parent.public_send(association).reorder(:sort_key)
      end

      # @rbs (untyped, ?authorization_context: untyped, **untyped) -> untyped
      def machine(parent, authorization_context: nil, **options)
        actor_id(parent)
        machine_class.new(parent, **options, transition_class:, association_name: association,
          solid_objects_registration: name, authorization_context:)
      end
    end
  end
end
