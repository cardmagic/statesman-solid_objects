# rbs_inline: enabled

ENV["PROTOTYPE_WORKER"] = "1"

require_relative "environment"
require_relative "boot"

$stdout.sync = true
puts "ready"
$stdin.gets
# @rbs runner: SolidObjects::EffectExecutor | SolidObjects::Worker
runner = (ARGV.first == "effects") ? SolidObjects::EffectExecutor.new : SolidObjects::Worker.new
processed = runner.run_once
runner.stop
puts JSON.generate(process: Process.pid, processed:)
