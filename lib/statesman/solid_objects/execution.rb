# rbs_inline: enabled

module Statesman
  module SolidObjects
    class Execution
      # @rbs @arguments: Hash[String, untyped]
      # @rbs @context: untyped
      # @rbs @definition: Registration
      # @rbs @parent: untyped
      # @rbs @write_started: bool

      # @rbs () -> Execution?
      def self.current
        ActiveSupport::IsolatedExecutionState[:statesman_solid_objects_execution]
      end

      # @rbs (Hash[String, untyped], untyped) -> void
      def initialize(arguments, context)
        @arguments = arguments
        @context = context
        @definition = SolidObjects.registrations.fetch(arguments.fetch("registration"))
        @parent = @definition.parent_class.find(arguments.fetch("parent_id"))
        @write_started = false
      end

      # @rbs () -> void
      def call
        within do
          machine = definition.machine(parent)
          if arguments.fetch("operation") == "initialize_state"
            persist(machine, "", definition.machine_class.initial_state, {})
          else
            machine.transition_to!(arguments.fetch("to"), arguments.fetch("metadata"))
          end
        end
      rescue Statesman::TransitionFailedError, Statesman::GuardFailedError => error
        code = error.is_a?(Statesman::GuardFailedError) ? "guard_failed" : "transition_failed"
        raise ::SolidObjects::Rejected.new(code:, message: error.message, details: { from: error.from, to: error.to })
      end

      # @rbs () -> nil
      def after_commit
        within do
          transition = definition.history(parent).find_by!(sort_key: arguments.fetch("sort_key"))
          definition.machine(parent).execute(:after_commit, arguments.fetch("from"), transition.to_state, transition)
        end
        nil
      end

      # @rbs (Registration, untyped) -> bool
      def matches?(registration, record)
        registration == definition && record.instance_of?(parent.class) && record.id == parent.id
      end

      # @rbs (untyped, String, String, Hash[untyped, untyped]) -> untyped
      def persist(observer, from, to, metadata)
        unless !@write_started && context.is_a?(::SolidObjects::CommitActionContext) && ActiveRecord::Base.connection.transaction_open?
          raise ArgumentError, "callback transitions require a new actor message"
        end
        @write_started = true

        transition = definition.history(parent).build(
          to_state: to, metadata:, sort_key: arguments.fetch("sort_key"), most_recent: true
        )
        observer.execute(:before, from, to, transition)
        previous_value = definition.transition_class.columns_hash.fetch("most_recent").null ? nil : false
        definition.history(parent).where(most_recent: true).update_all(most_recent: previous_value)
        transition.save!
        observer.execute(:after, from, to, transition)
        return transition if definition.after_commit == :effect

        connection = ActiveRecord::Base.connection
        connection.add_transaction_record(
          Statesman::Adapters::ActiveRecordAfterCommitWrap.new(connection) do
            within { observer.execute(:after_commit, from, to, transition) }
          end
        )
        transition
      end

      private

      attr_reader :arguments, :context, :definition, :parent

      # @rbs () { () -> untyped } -> untyped
      def within
        previous = self.class.current
        ActiveSupport::IsolatedExecutionState[:statesman_solid_objects_execution] = self
        yield
      ensure
        ActiveSupport::IsolatedExecutionState[:statesman_solid_objects_execution] = previous
      end
    end
  end
end
