# Tag releases

GitHub Actions runs `.github/workflows/ci.yml` on pushes, pull requests, and
manual requests. SQLite runs the full Minitest, Standard, RuboCop, RBS, and
Steep pipeline plus a gem build. PostgreSQL 18 and MySQL 8.4 run the tests
against disposable service databases.

Only a `v*` tag pushed to `cardmagic/statesman-solid_objects` can run the
release job. That job waits for all three checks, verifies that the tag
equals `v` plus `Statesman::SolidObjects::VERSION`, and builds the gem before
requesting publishing credentials. It pushes the exact built artifact to
RubyGems.org and creates a GitHub Release with that gem attached.

Ordinary pushes, pull requests, fork workflows, and manual workflow requests
do not publish. The release job alone has `id-token: write` and
`contents: write`; test jobs have read-only repository access. Actions are
pinned to commit SHAs, and checkouts do not retain Git credentials.

## Trusted publisher

RubyGems uses the following identity:

| Setting | Value |
| --- | --- |
| Gem | `statesman-solid_objects` |
| Repository owner | `cardmagic` |
| Repository name | `statesman-solid_objects` |
| Workflow filename | `ci.yml` |
| Environment | `release` |

The GitHub `release` environment permits only tags matching `v*`, with no
manual approval required. RubyGems trusts that environment and workflow via
OIDC; no long-lived RubyGems API key is stored in GitHub.

Trusted publishing was verified end to end on September 12, 2026. The
[v0.1.0 release run](https://github.com/cardmagic/statesman-solid_objects/actions/runs/34702202725)
passed all checks, obtained OIDC credentials, published to
[RubyGems](https://rubygems.org/gems/statesman-solid_objects/versions/0.1.0),
and created the
[GitHub Release](https://github.com/cardmagic/statesman-solid_objects/releases/tag/v0.1.0).
The downloaded RubyGems and GitHub artifacts had identical SHA-256 checksums,
and the published gem was installed and loaded successfully.

That first upload converted the pending publisher into the gem's regular
trusted publisher. Its initial expiration warning no longer applies;
subsequent releases use the same workflow without repeating setup. Keep the
RubyGems publisher configuration aligned if the repository, workflow filename,
or environment changes.
See the [RubyGems trusted-publishing guide](https://guides.rubygems.org/trusted-publishing/).

## Publish a version

1. Update `lib/statesman/solid_objects/version.rb`, date the matching
   `CHANGELOG.md` entry, and update the README's release status. Regenerate
   `Gemfile.lock` with Bundler and update version-specific package tests.
2. Run `bundle exec rake` and `bundle exec rake build`.
3. Commit and push `main`; wait for all CI checks to pass.
4. Push a new annotated tag matching the version. For example, after updating
   the package to `0.1.1`:

   ```sh
   git tag -a v0.1.1 -m "Version 0.1.1"
   git push origin v0.1.1
   ```

5. Watch that tag's CI run. Verify the RubyGems version, GitHub Release, and
   attached artifact before announcing publication.

Configuration changes and ordinary commits do not publish a gem; publication
requires pushing a new version tag. Do not reuse the existing `v0.1.0` tag.

If the RubyGems upload succeeds but GitHub Release creation fails, the gem is
already published. Check both services before retrying; RubyGems versions
cannot be overwritten. Finish the missing GitHub Release instead of pushing
the same gem again.
