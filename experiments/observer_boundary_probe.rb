# rbs_inline: enabled

require "database_test_helper"
require "statesman"
require "statesman/adapters/active_record"
require "timeout"

class ObserverBoundaryMachine
  include Statesman::Machine

  state :pending, initial: true
  state :completed
  transition from: :pending, to: :completed

  before_transition { |events| events << :before }
  after_transition { |events| events << :after }
  after_transition(after_commit: true) { |events| events << :after_commit }
end

class ObserverBoundaryActor < SolidObjects::Actor
  actor_type "statesman-observer-boundary"

  attribute :status, default: "pending"

  # @rbs (action: String) -> String
  def transition(action:)
    self.status = "completed"
    commit_action(action)
    status
  end
end

class ObserverBoundaryTest < ActiveSupport::TestCase
  # @rbs @events: Array[Symbol]
  # @rbs @observer: ObserverBoundaryMachine

  setup do
    @events = []
    @observer = ObserverBoundaryMachine.new(@events)
    SolidObjects.configuration.max_attempts = 1
    SolidObjects.configuration.logger = Logger.new(File::NULL)
  end

  test "a caller-local commit action can invoke the original observer" do
    register_observer

    result = ObserverBoundaryActor.ref("local").transition(action: "observe_transition")

    assert_equal "completed", result
    assert_equal [:before, :after, :after_commit], @events
    assert_equal 1, SolidObjectsTestDomainRecord.count
  end

  test "the original observer can enter a durable invocation payload" do
    arguments = SolidObjects::Serialization.dump({observer: @observer})

    assert_same @observer, arguments.fetch("observer")
  end

  test "a worker started before the invocation can execute its observer action" do
    reference = ObserverBoundaryActor.ref("worker")
    ActiveRecord::Base.connection_pool.disconnect!
    signal_reader, signal_writer = IO.pipe
    result_reader, result_writer = IO.pipe
    worker_process = fork_worker(signal_reader, signal_writer, result_reader, result_writer)
    signal_reader.close
    result_writer.close
    register_observer

    message = reference.async.transition(action: "observe_transition")
    signal_writer.puts("run")
    signal_writer.close

    outcome = Timeout.timeout(15) { result_reader.gets }
    Timeout.timeout(15) { Process.wait(worker_process) }
    worker_process = nil
    assert_equal "finished\n", outcome
    persisted_message = SolidObjects::Message.find(message.id)
    failure = persisted_message.error&.slice("class", "message")
    assert persisted_message.completed?, "Worker could not execute the caller's observer: #{failure.inspect}"
    assert_equal [:before, :after, :after_commit], @events
  ensure
    [signal_reader, signal_writer, result_reader, result_writer].compact.each do |pipe|
      pipe.close unless pipe.closed?
    end
    if worker_process
      Process.kill("TERM", worker_process)
      Process.wait(worker_process)
    end
  end

  private

  # @rbs () -> void
  def register_observer
    observer = @observer
    SolidObjects.register_commit_action(:observe_transition) do
      transition = Statesman::Adapters::MemoryTransition.new("pending", "completed", 10, {})
      observer.execute(:before, "pending", "completed", transition)
      SolidObjectsTestDomainRecord.create!(name: "completed")
      observer.execute(:after, "pending", "completed", transition)
      connection = ActiveRecord::Base.connection
      connection.add_transaction_record(
        Statesman::Adapters::ActiveRecordAfterCommitWrap.new(connection) do
          observer.execute(:after_commit, "pending", "completed", transition)
        end
      )
    end
  end

  # @rbs (IO, IO, IO, IO) -> Integer
  def fork_worker(signal_reader, signal_writer, result_reader, result_writer)
    Process.fork do
      signal_writer.close
      result_reader.close
      signal_reader.gets
      worker = SolidObjects::Worker.new
      worker.run_once
      worker.stop
      result_writer.puts("finished")
      result_writer.close
      exit! 0
    rescue => error
      result_writer.puts("#{error.class}: #{error.message}")
      result_writer.close
      exit! 1
    end
  end
end
