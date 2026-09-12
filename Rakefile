# rbs_inline: enabled

require "rake/testtask"
require "rubygems/package"

Rake::TestTask.new do |task|
  task.libs << "test"
  task.pattern = "test/**/*_test.rb"
end

task :build do
  # @rbs specification: untyped
  specification = Gem::Specification.load("statesman-solid_objects.gemspec")
  mkdir_p "pkg"
  Gem::Package.build(specification, false, false, File.join("pkg", specification.file_name))
end

task :standard do
  ruby Gem.bin_path("standard", "standardrb"), "lib", "test", "Gemfile", "Rakefile", "Steepfile", "statesman-solid_objects.gemspec"
end

task :rubocop do
  ruby Gem.bin_path("rubocop", "rubocop")
end

task :rbs do
  # @rbs core_root: String
  core_root = Gem::Specification.find_by_name("solid_objects").full_gem_path
  ruby Gem.bin_path("rbs-inline", "rbs-inline"), "--output", "sig/generated", "lib"
  ruby Gem.bin_path("rbs", "rbs"), "-I", File.join(core_root, "sig/generated"),
    "-I", File.join(core_root, "sig/support"), "-I", "sig/generated", "validate"
end

task :steep do
  ruby Gem.bin_path("steep", "steep"), "check", "--jobs=2"
end

task default: [ :test, :standard, :rubocop, :rbs, :steep ]
