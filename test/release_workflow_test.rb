# rbs_inline: enabled

require "minitest/autorun"
require "yaml"
require "open3"
require "tmpdir"
require_relative "../lib/statesman/solid_objects/version"

class ReleaseWorkflowTest < Minitest::Test
  # @rbs () -> void
  def test_release_waits_for_every_database_and_quality_check
    assert File.file?(workflow_path), "the tag release workflow must exist"
    assert_equal [ "mysql", "postgresql", "sqlite" ], workflow.fetch("jobs").fetch("release").fetch("needs").sort
    assert_includes workflow.fetch("jobs").fetch("sqlite").fetch("steps").map { |step| step["run"] }, "bundle exec rake"
    %w[postgresql mysql].each do |database|
      assert_includes workflow.fetch("jobs").fetch(database).fetch("steps").map { |step| step["run"] }, "bundle exec rake test"
    end
  end

  # @rbs () -> void
  def test_only_canonical_tag_pushes_can_request_publishing_credentials
    release = workflow.fetch("jobs").fetch("release")
    assert_equal "github.repository == 'cardmagic/statesman-solid_objects' && github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')", release["if"]
    assert_equal "release", release["environment"]
    assert_equal({ "contents" => "write", "id-token" => "write" }, release["permissions"])
    assert_equal({ "contents" => "read" }, workflow.fetch("permissions"))
    workflow.fetch("jobs").except("release").each_value do |job|
      refute job.fetch("permissions", {}).key?("id-token")
    end
    assert_equal %w[pull_request push workflow_dispatch], workflow.fetch("on").keys.sort
  end

  # @rbs () -> void
  def test_a_matching_version_tag_selects_the_exact_gem_artifact
    status, output, errors = verify_tag("v#{Statesman::SolidObjects::VERSION}")

    assert status.success?, errors
    assert_equal "gem_path=pkg/statesman-solid_objects-#{Statesman::SolidObjects::VERSION}.gem\n", output
  end

  # @rbs () -> void
  def test_a_mismatched_version_tag_stops_before_selecting_an_artifact
    status, output, = verify_tag("v999.0.0")

    refute status.success?
    assert_empty output
  end

  # @rbs () -> void
  def test_release_builds_before_oidc_and_publishes_the_verified_artifact
    steps = workflow.fetch("jobs").fetch("release").fetch("steps")
    publishing = steps.drop_while { |step| step["id"] != "version" }
    assert_equal 5, publishing.length
    assert_equal "bundle exec rake build", publishing[1]["run"]
    assert_match %r{\Arubygems/configure-rubygems-credentials@[0-9a-f]{40}\z}, publishing[2]["uses"]
    refute publishing[2].key?("with")
    assert_equal 'gem push "$GEM_PATH_TO_PUSH"', publishing[3]["run"]
    assert_equal "${{ steps.version.outputs.gem_path }}", publishing[3].fetch("env").fetch("GEM_PATH_TO_PUSH")
    assert_match %r{\Asoftprops/action-gh-release@[0-9a-f]{40}\z}, publishing[4]["uses"]
    assert_equal "${{ steps.version.outputs.gem_path }}", publishing[4].fetch("with").fetch("files")
    steps.select { |step| step["uses"] }.each do |step|
      assert_match(/@[0-9a-f]{40}\z/, step["uses"])
    end
    checkout = steps.find { |step| step["uses"]&.start_with?("actions/checkout@") }
    assert_equal false, checkout.fetch("with").fetch("persist-credentials")
  end

  private

  # @rbs () -> String
  def workflow_path
    File.expand_path("../.github/workflows/ci.yml", __dir__)
  end

  # @rbs () -> Hash[String, untyped]
  def workflow
    YAML.load_file(workflow_path)
  end

  # @rbs (String) -> [untyped, String, String]
  def verify_tag(tag)
    step = workflow.fetch("jobs").fetch("release").fetch("steps").find { |candidate| candidate["id"] == "version" }
    refute_nil step, "the release must verify its version before requesting credentials"

    Dir.mktmpdir("statesman-release-") do |directory|
      output_path = File.join(directory, "output")
      environment = {
        "GITHUB_REF_NAME" => tag,
        "GITHUB_OUTPUT" => output_path,
        "PATH" => [ File.dirname(RbConfig.ruby), ENV.fetch("PATH") ].join(File::PATH_SEPARATOR)
      }
      _, errors, status = Open3.capture3(environment, "bash", "-e", "-o", "pipefail", "-c", step.fetch("run"), chdir: File.expand_path("..", __dir__))
      [ status, File.exist?(output_path) ? File.read(output_path) : "", errors ]
    end
  end
end
