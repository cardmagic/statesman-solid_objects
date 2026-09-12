# rbs_inline: enabled

require_relative "lib/statesman/solid_objects/version"

# @rbs specification: untyped
Gem::Specification.new do |specification|
  specification.name = "statesman-solid_objects"
  specification.version = Statesman::SolidObjects::VERSION
  specification.authors = [ "Solid Objects contributors" ]
  specification.summary = "Serialized Statesman transitions for Rails"
  specification.description = "A registered-machine Statesman storage adapter backed by Solid Objects mailboxes and transactional Active Record writes."
  specification.homepage = "https://solidobjects.dev"
  specification.license = "MIT"
  specification.required_ruby_version = ">= 3.3"
  specification.metadata = { "rubygems_mfa_required" => "true", "allowed_push_host" => "https://rubygems.org" }
  specification.files = Dir["lib/**/*", "sig/**/*", "docs/*.md", "README.md", "CHANGELOG.md", "MIT-LICENSE"]
  specification.require_paths = [ "lib" ]
  specification.add_dependency "solid_objects", "~> 0.14", ">= 0.14.6"
  specification.add_dependency "statesman", "~> 13.3"
end
