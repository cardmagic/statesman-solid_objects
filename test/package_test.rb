# rbs_inline: enabled

require_relative "support/environment"
require "active_support/testing/autorun"
require "rubygems/package"
require "rubygems/installer"
require "open3"

class PackageTest < Minitest::Test
  # @rbs () -> void
  def test_built_gem_installs_and_loads_outside_the_workspace
    specification = Gem::Specification.load(File.expand_path("../statesman-solid_objects.gemspec", __dir__))
    Dir.mktmpdir("statesman-package-") do |directory|
      package = File.join(directory, "statesman-solid_objects.gem")
      capture_io { Gem::Package.build(specification, true, false, package) }
      installation = File.join(directory, "installed")
      Gem::Installer.at(package, install_dir: installation, ignore_dependencies: true, document: []).install
      script = 'require "statesman-solid_objects"; puts Gem.loaded_specs.fetch("statesman-solid_objects").full_gem_path; puts SolidObjects::VERSION'
      output, errors, status = Bundler.with_unbundled_env do
        Open3.capture3({ "GEM_HOME" => installation, "GEM_PATH" => ([ installation ] + Gem.path).join(File::PATH_SEPARATOR) },
          RbConfig.ruby, "-e", script, chdir: directory)
      end

      assert status.success?, errors
      assert_equal File.join(installation, "gems/statesman-solid_objects-0.1.0"), output.lines.first.strip
      assert_equal "0.14.6", output.lines.last.strip
    end
  end

  # @rbs () -> void
  def test_default_gem_entrypoint_loads_the_adapter
    require "statesman-solid_objects"

    assert_equal "0.1.0", Statesman::SolidObjects::VERSION
    assert_operator Gem.loaded_specs.fetch("solid_objects").version, :>=, Gem::Version.new("0.14.6")
  end

  # @rbs () -> void
  def test_package_declares_released_runtime_dependencies
    path = File.expand_path("../statesman-solid_objects.gemspec", __dir__)
    assert File.file?(path), "the standalone gemspec must exist"
    specification = Gem::Specification.load(path)

    assert_equal "statesman-solid_objects", specification.name
    assert_equal "0.1.0", specification.version.to_s
    core = specification.runtime_dependencies.find { |dependency| dependency.name == "solid_objects" }
    assert core.requirement.satisfied_by?(Gem::Version.new("0.14.6"))
    refute core.requirement.satisfied_by?(Gem::Version.new("0.14.5"))
    assert_includes specification.runtime_dependencies.map(&:name), "statesman"
  end
end
