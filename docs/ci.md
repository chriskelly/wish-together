# CI and signing

Scope: the workflows that gate a PR, deploy the web app, and sign iOS builds, with the
secrets and pinned versions they use. Read before changing one of those workflows, a
secret, or a lane.

## Web

`.github/workflows/ci-web.yml` runs on every PR — format gate
(`dart format --output=none --set-exit-if-changed .`), `flutter analyze`,
`flutter test --coverage`, `flutter build web` — then deploys a Firebase Hosting **preview
channel** (`pr-<number>`, commented on the PR). Pushes to `master` run the same checks and
**deploy live** to `https://wishtogether.gift`. Web builds pass `--no-wasm-dry-run`, which
suppresses the dry run's advisory to switch to `--wasm`. The pipeline stays on JavaScript
because the upload sends `main.dart.js.map` and the guards read `main.dart.js`; a `--wasm`
build executes `main.dart.wasm`, whose DWARF symbols this pipeline does not upload.
`.github/workflows/ci-web-cleanup.yml` deletes the preview channel when the PR closes. Both
authenticate with the `FIREBASE_SERVICE_ACCOUNT` repository secret (a service-account JSON) via
`google-github-actions/auth`; `.github/workflows/ci-web.yml` additionally pins the Flutter version, and both
pin firebase-tools. Coverage is uploaded as the `coverage-lcov` artifact and is **report-only**
(no threshold). Preview deploys are skipped for pull requests from forks and Dependabot,
which do not receive repository secrets. `.github/workflows/lint.yml` separately runs
actionlint, shellcheck over every tracked `.sh` script, the preview-auth script's test suite,
the dev-script tests and the Fastlane gates.

## iOS

All on GitHub's `xcode-27` runners — arm64, macOS 27, Xcode 27 / iOS 27 SDK —
with the same pinned Flutter version. The image updates in place, so the Xcode
minor can move under us. Every iOS build prints `xcodebuild -version` and the
iPhoneOS SDK version, and fails unless the major is 27 or newer, so a runner-image
change cannot silently build against an SDK App Store Connect rejects: uploads
need the iOS 27 SDK from April 2027.

- `.github/workflows/ci-ios.yml` — the only PR-triggered iOS check: `flutter test` +
  `flutter build ios --simulator` (compile gate, no signing).
- `.github/workflows/testflight-release.yml` — chained after **iOS CI** succeeds on a PR
  (`workflow_run`, so it never shows up as a permanently-Skipped check) and uploads an
  internal TestFlight build. **Opt out** per PR by adding the `no-deploy` label. It names each
  run `TestFlight — PR <number>`; a run whose payload carries no PR is named
  `TestFlight — <head branch>` (the payload sometimes omits it for a same-repo run; a
  master push gets `TestFlight — master` and skips the job), and a manual dispatch uses its
  `pr_number` input. It comments the build number and the source commit on the PR. A
  `workflow_run` workflow runs the default branch's workflow file in its context, so a
  change to this workflow takes effect only after merge, and the run's own `head_sha` is
  **not** the code it built; the checkout uses
  `github.event.workflow_run.head_sha` (the iOS CI run that triggered it). Trace a build by
  its run name, its PR comment or that payload, never by the run's own `head_sha`.
- `.github/workflows/app-store-release.yml` — on a `v*` tag or manual dispatch, uploads and
  submits for App Store review. Screenshots are uploaded by hand to the editable version first
  and the lane passes `skip_screenshots: true`, so it never touches them; see
  `.agents/skills/appstore-screenshots/`.
- `.github/workflows/clear-release-notes.yml` — runs when *App Store Release* succeeds; the
  only workflow that commits, and it pushes with `[skip ci]` (see `docs/release.md`).

## Dependabot auto-merge

`.github/workflows/dependabot-auto-merge.yml` enables GitHub auto-merge for
non-major Dependabot PRs (update type `version-update:semver-patch` or
`version-update:semver-minor`). It runs on `pull_request_target` because
Dependabot-triggered `pull_request` runs get a read-only `GITHUB_TOKEN`; it never
checks out PR code. Because this is a public repository, an Actions event policy
must allow `pull_request_target` for this workflow file (GitHub blocks that event
by default in public repositories). Every run first disables any existing
auto-merge for the PR, then re-arms it only after re-checking eligibility, so a
major or unknown update, a failed metadata/preflight check, or a non-Dependabot
commit pushed to the branch leaves auto-merge off. `dependabot/fetch-metadata`
verifies only the first commit, so the workflow also requires every commit in the
PR to be authored by `dependabot[bot]`, committed by `dependabot[bot]` or GitHub's
`web-flow`, and carry a verified signature. A stale head is refused with
`--match-head-commit`.

The merge uses the `AUTO_MERGE_TOKEN` repository secret, a fine-grained personal
access token with **Contents: read and write**, **Pull requests: read and write**
and **Workflows: read and write** on this repository (the Workflows permission is
needed to merge the `github-actions` Dependabot PRs that edit workflow files).
`GITHUB_TOKEN` cannot be used to merge: a push attributed to it does not trigger
other workflows, so the post-merge `push` runs (Web CI's live deploy, Rules CI's
rules deploy, iOS CI) would never start. The workflow's own `GITHUB_TOKEN` stays
read-only.

Auto-merge completes only when the required status checks on `master` pass. Before
enabling auto-merge the workflow fails closed unless the `master` ruleset requires
all four PR checks: `Test & build (iOS)`, `Analyze, test, build & deploy`,
`Emulator suite` and `Workflows, Fastlane, scripts & dev runner`.
`.github/workflows/ci-rules.yml` and `.github/workflows/lint.yml` therefore run on
every PR (their `push` triggers stay path-scoped), so no required check is missing.
**Allow auto-merge** must also be on for GitHub to hold a pending PR; when it is off,
`gh pr merge --auto` fails while checks are outstanding and merges only a PR whose
requirements are already met. Merging a Dependabot PR triggers the same `push`
workflows as a manual merge: Web CI deploys live on every merge, and Rules CI
re-runs and republishes the rules only when the merge matches its `push` paths.

## Signing and secrets

Signing uses fastlane [`match`](https://docs.fastlane.tools/actions/match/) against the
private certificate repo `chriskelly/ios-match-certs`; uploads use an App Store Connect API
key. Secrets: `MATCH_GIT_URL`, `MATCH_PASSWORD`, `MATCH_GIT_PRIVATE_KEY`,
`APP_STORE_CONNECT_API_KEY_KEY_ID`, `APP_STORE_CONNECT_API_KEY_ISSUER_ID`,
`APP_STORE_CONNECT_API_KEY_CONTENT` (base64 of the `.p8`), and `SENTRY_AUTH_TOKEN` for the dSYM
upload, which also reads the `SENTRY_DSN` variable (see `docs/diagnostics.md` → Builds,
environments and source maps).
`fastlane/` holds the `Appfile`, `Matchfile`, and the `Fastfile` lanes (`testflight_release`,
`app_store_release`); the same workflows pin Ruby `4.0`. The release lanes run
`flutter build ipa` and switch the project to manual signing with the match profile.
`aps-environment` is `production` in `Runner.entitlements` (Release/Profile, used by
TestFlight) and `development` in `Runner-Debug.entitlements` (Debug).

Security posture: `.github/workflows/testflight-release.yml` runs the *PR's*
`fastlane/Fastfile` and app code with the `match` signing key, App Store Connect API key
and Sentry auth token in the environment. It is restricted to same-repo pull requests
and the `no-deploy` label opts a PR out — but anyone who can push a branch reaches those
secrets' effects. Add a GitHub `environment` with required reviewers if that needs a
human gate.

The release workflows require `StrictHostKeyChecking yes` (for `github.com` and the
`webfactory/ssh-agent` deploy-key alias) and install `.github/known_hosts` (GitHub's published
keys from `https://api.github.com/meta`): TestFlight prefers the default branch's copy (falling
back to the checked-out copy only while that branch predates the file); the App Store path reads
the checked-out ref (a `v*` tag, or the branch chosen for a manual run). A host key that differs
from that committed file fails the clone before signing.

## One-time local setup

On a Mac with Xcode: `bundle install`, then `bundle exec fastlane match appstore` to create
or renew the signing assets in the cert repo (add a read-only deploy key to the cert repo and
set `MATCH_GIT_PRIVATE_KEY`). The signing lanes also need Node 26: the archive guard that proves
the Sentry defines reached the build runs `scripts/check-ipa-diagnostics.mjs` before the symbol
upload. Before the first `app-store-release`, the App Store Connect
listing (description, screenshots, privacy) must be complete — precheck validates the live
listing, not the PR. The lane creates or updates the editable App Store version for the tag;
the listing itself is maintained in App Store Connect **except for What's New**, which lives
in git (see `docs/release.md`).

Running the lanes locally does not need Bundler: this repo's lockfile pins bundler 2.4.20,
which may be absent for a newer Ruby — `fastlane match appstore` (without `bundle exec`)
works with a globally installed fastlane. If fastlane reports an invalid Apple session,
delete the stale cookie at `~/.fastlane/spaceship/<apple-id>/cookie` and log in again.
