# rbs_inline: enabled

require "solid_objects"
require "statesman"
require "statesman/adapters/active_record"
require_relative "solid_objects/version"
require_relative "solid_objects/registration"
require_relative "solid_objects/execution"
require_relative "solid_objects/actor"
require_relative "solid_objects/adapter"

module Statesman
  module SolidObjects
    # @rbs @registrations: Hash[String, Registration]

    # @rbs () -> Hash[String, Registration]
    def self.registrations
      @registrations ||= {}
    end

    # @rbs (String | Symbol, **untyped) -> Registration
    def self.register(name, **options)
      registrations[name.to_s] = Registration.new(name: name.to_s, **options)
    end

    # @rbs () -> void
    def self.install
      ::SolidObjects.registry.register(Actor.actor_type, Actor)
      ::SolidObjects.register_commit_action(:statesman_transition) do |arguments, context|
        Execution.new(arguments, context).call
      end
      ::SolidObjects.register_effect(:statesman_after_commit) do |arguments, context|
        Execution.new(arguments, context).after_commit
      end
      Statesman.configure { storage_adapter(Adapter) }
    end
  end
end
