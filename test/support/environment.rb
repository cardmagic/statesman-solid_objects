# rbs_inline: enabled

require "bundler/setup"
require "solid_objects"
require "solid_objects/test_helper"
require "statesman"
require "statesman/adapters/active_record"
require "tmpdir"

# @rbs database_url: String?
database_url = ENV["SOLID_OBJECTS_DATABASE_URL"]
database_directory = Dir.mktmpdir("statesman-prototype-") unless database_url || ENV["PROTOTYPE_DATABASE"]
ENV["PROTOTYPE_DATABASE"] ||= File.join(database_directory, "test.sqlite3") if database_directory
ActiveRecord::Base.establish_connection(
  database_url ? { url: database_url, pool: 20 } :
    { adapter: "sqlite3", database: ENV.fetch("PROTOTYPE_DATABASE"), pool: 20, timeout: 5_000 }
)

core_root = Gem::Specification.find_by_name("solid_objects").full_gem_path
%w[record process instance message ready_message claimed_message reminder effect broadcast dead_letter].each do |model|
  require File.join(core_root, "app/models/solid_objects", model)
end

require_relative "../../lib/statesman/solid_objects"
require_relative "models"

unless ENV["PROTOTYPE_WORKER"]
  ActiveRecord::Migration.verbose = false
  ActiveRecord::MigrationContext.new(File.join(core_root, "db/migrate")).migrate
  ActiveRecord::Schema.define do
    create_table :prototype_orders do |table|
      table.integer :tenant_id, null: false, default: 1
      table.integer :remaining, null: false, default: 1
      table.string :callback_failure
      table.string :label, default: "persisted"
    end

    create_table :prototype_transitions do |table|
      table.bigint :prototype_order_id, null: false
      table.string :to_state, null: false
      table.integer :sort_key, null: false
      table.json :metadata
      table.boolean :most_recent
      table.timestamps
    end
    add_index :prototype_transitions, [ :prototype_order_id, :sort_key ], unique: true
    add_index :prototype_transitions, [ :prototype_order_id, :most_recent ], unique: true

    create_table :prototype_events do |table|
      table.bigint :prototype_order_id, null: false
      table.string :phase, null: false
      table.integer :history_size, null: false
      table.integer :transaction_depth, null: false
      table.string :label
      table.string :request_tag
      table.integer :executor_process
    end
  end
end

at_exit do
  SolidObjects.reset_caller_process!
  ActiveRecord::Base.connection_pool.disconnect!
  FileUtils.remove_entry(database_directory) if database_directory
end
