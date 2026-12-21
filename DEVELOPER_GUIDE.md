# Developer's Guide

## Layout

- `examples/`: various examples of Google Cloud client usage
- `generated/`: the generated Google Cloud API packages (see
  [`generated/README.md`](generated/README.md) for generation instructions)
- `pkgs/`: hand-written API and support packages (see
  [`pkgs/README.md`](pkgs/README.md) for package-specific instructions)
- `tests/`: unit and integration tests for the generated cloud APIs

The dependency graph for the current set of packages, both
<img
  src="https://img.shields.io/badge/%20-handwritten-fed7aa?labelColor=ea580c&style=flat-square"
  alt="handwritten"
  align="absmiddle">
and
<img
  src="https://img.shields.io/badge/%20-generated-dbeafe?labelColor=2563eb&style=flat-square"
  alt="generated"
  align="absmiddle">:

<!-- DEPS_DIAGRAM_START -->
```mermaid
graph TD
  classDef generated fill:#dbeafe,stroke:#2563eb,stroke-width:2px,color:#1e3a8a
  classDef handwritten fill:#fed7aa,stroke:#ea580c,stroke-width:2px,color:#7c2d12

  subgraph Tier0 ["Tier 0 (Publish First)"]
    google_cloud["google_cloud"]:::handwritten
    google_cloud_auth["auth"]:::handwritten
    google_cloud_protobuf["protobuf"]:::generated
  end

  subgraph Tier1 ["Tier 1"]
    google_cloud_api["api"]:::generated
    google_cloud_common["common"]:::generated
    google_cloud_logging_type["logging_type"]:::generated
    google_cloud_rpc["rpc"]:::generated
    google_cloud_type["type"]:::generated
  end

  subgraph Tier2 ["Tier 2"]
    google_cloud_compute_v1["compute_v1"]:::generated
    google_cloud_iam_v1["iam_v1"]:::generated
    google_cloud_language_v2["language_v2"]:::generated
    google_cloud_location["location"]:::generated
    google_cloud_longrunning["longrunning"]:::generated
    google_cloud_pubsub["pubsub"]:::handwritten
    google_cloud_storage["storage"]:::handwritten
  end

  subgraph Tier3 ["Tier 3"]
    google_cloud_ai_generativelanguage_v1beta["ai_generativelanguage_v1beta"]:::generated
    google_cloud_aiplatform_v1beta1["aiplatform_v1beta1"]:::generated
    google_cloud_firestore_v1["firestore_v1"]:::generated
    google_cloud_functions_v2["functions_v2"]:::generated
    google_cloud_logging_v2["logging_v2"]:::generated
    google_cloud_secretmanager_v1["secretmanager_v1"]:::generated
    google_cloud_tasks_v2["tasks_v2"]:::generated
  end

  subgraph Tier4 ["Tier 4"]
    google_cloud_logging["logging"]:::handwritten
  end

  subgraph Tier5 ["Tier 5 (Publish Last)"]
    google_cloud_shelf["shelf"]:::handwritten
  end

  google_cloud_ai_generativelanguage_v1beta --> google_cloud_longrunning
  google_cloud_ai_generativelanguage_v1beta --> google_cloud_protobuf
  google_cloud_ai_generativelanguage_v1beta --> google_cloud_rpc
  google_cloud_ai_generativelanguage_v1beta --> google_cloud_type
  google_cloud_aiplatform_v1beta1 --> google_cloud_api
  google_cloud_aiplatform_v1beta1 --> google_cloud_iam_v1
  google_cloud_aiplatform_v1beta1 --> google_cloud_location
  google_cloud_aiplatform_v1beta1 --> google_cloud_longrunning
  google_cloud_aiplatform_v1beta1 --> google_cloud_protobuf
  google_cloud_aiplatform_v1beta1 --> google_cloud_rpc
  google_cloud_aiplatform_v1beta1 --> google_cloud_type
  google_cloud_api --> google_cloud_protobuf
  google_cloud_common --> google_cloud_protobuf
  google_cloud_compute_v1 --> google_cloud_protobuf
  google_cloud_compute_v1 --> google_cloud_rpc
  google_cloud_firestore_v1 --> google_cloud_longrunning
  google_cloud_firestore_v1 --> google_cloud_protobuf
  google_cloud_firestore_v1 --> google_cloud_rpc
  google_cloud_firestore_v1 --> google_cloud_type
  google_cloud_functions_v2 --> google_cloud_iam_v1
  google_cloud_functions_v2 --> google_cloud_location
  google_cloud_functions_v2 --> google_cloud_longrunning
  google_cloud_functions_v2 --> google_cloud_protobuf
  google_cloud_functions_v2 --> google_cloud_rpc
  google_cloud_functions_v2 --> google_cloud_type
  google_cloud_iam_v1 --> google_cloud_protobuf
  google_cloud_iam_v1 --> google_cloud_rpc
  google_cloud_iam_v1 --> google_cloud_type
  google_cloud_language_v2 --> google_cloud_protobuf
  google_cloud_language_v2 --> google_cloud_rpc
  google_cloud_location --> google_cloud_protobuf
  google_cloud_location --> google_cloud_rpc
  google_cloud_logging --> google_cloud_logging_type
  google_cloud_logging --> google_cloud_logging_v2
  google_cloud_logging_type --> google_cloud_protobuf
  google_cloud_logging_v2 --> google_cloud_api
  google_cloud_logging_v2 --> google_cloud_logging_type
  google_cloud_logging_v2 --> google_cloud_longrunning
  google_cloud_logging_v2 --> google_cloud_protobuf
  google_cloud_logging_v2 --> google_cloud_rpc
  google_cloud_longrunning --> google_cloud_protobuf
  google_cloud_longrunning --> google_cloud_rpc
  google_cloud_pubsub --> google_cloud
  google_cloud_pubsub --> google_cloud_rpc
  google_cloud_rpc --> google_cloud_protobuf
  google_cloud_secretmanager_v1 --> google_cloud_iam_v1
  google_cloud_secretmanager_v1 --> google_cloud_location
  google_cloud_secretmanager_v1 --> google_cloud_protobuf
  google_cloud_secretmanager_v1 --> google_cloud_rpc
  google_cloud_shelf --> google_cloud_logging
  google_cloud_storage --> google_cloud
  google_cloud_storage --> google_cloud_protobuf
  google_cloud_storage --> google_cloud_rpc
  google_cloud_tasks_v2 --> google_cloud_iam_v1
  google_cloud_tasks_v2 --> google_cloud_location
  google_cloud_tasks_v2 --> google_cloud_protobuf
  google_cloud_tasks_v2 --> google_cloud_rpc
  google_cloud_type --> google_cloud_protobuf

  linkStyle 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,43,44,45,46,47,48,51,52,53,54,55,56,57 stroke:#3b82f6
  linkStyle 42,49,50 stroke:#f97316
```
<!-- DEPS_DIAGRAM_END -->

## Testing

Code changes should be covered by tests. Prefer integration tests to mocks
when writing tests for code that communicates directly with Google Cloud
services.

### Running against Google Cloud

Some integration tests require access to a real Google Cloud project. These
tests are tagged with `@Tags(['google-cloud'])` and are not run by default,
i.e., `dart test` will not run them.

To run these tests locally (they are automatically run for PRs using
[Google Cloud Build](.gcb)):

1.  **Configure your project:**
    ```bash
    $ gcloud config set project <project-id>
    ```

> [!NOTE]
> You can create a new Google Cloud project for testing using the
> [Google Cloud Console].

2.  **Authenticate:**
    ```bash
    $ gcloud auth application-default login
    ```

> [!NOTE]
> Some tests may require additional scopes. For example:
> ```bash
> $ gcloud auth application-default login --scopes=https://www.googleapis.com/auth/cloud-platform,https://www.googleapis.com/auth/generative-language
> ```

3.  **Run the tests:**
    ```bash
    $ # NOTE: you can run this command in the repository root directory (to
    $ # run all tests) or in any subdirectory (to run only the tests in that
    $ # subdirectory).
    $ GOOGLE_CLOUD_PROJECT=$(gcloud config get-value project) dart test . -P google-cloud
    ```

#### Troubleshooting

*   **Missing Scopes:** If a test fails with `insufficient_scope`, check the error message for the required scope URL and re-authenticate with that scope.
*   **Disabled APIs:** If a test fails with a `ForbiddenException` stating an API has not been used, follow the URL in the error message to enable the API in the Google Cloud Console.

### Running against the Firebase Emulators Suite

Some integration tests require access to the [Firebase Emulators Suite][]. These
tests are tagged with `@Tags(['firebase-emulator'])` and are not run by default,
i.e., `dart test` will not run them.

To run these tests locally (they are automatically run for PRs using a GitHub workflow):

```bash
$ firebase emulators:exec \
    --config=firestore_emulators/firebase.json \
    "GOOGLE_CLOUD_PROJECT=test-project dart test -P firebase-emulator ."
```

See the [Firebase emulator configuration](firestore_emulators/).

### Coverage

The `Coverage` job in the
[Dart Checks workflow](.github/workflows/dart_checks.yaml) runs the VM unit
tests with coverage and uploads the report to
[Codecov](https://app.codecov.io/gh/googleapis/google-cloud-dart). Tests that
are not run by default (see above) do not count towards coverage, and
[`codecov.yml`](codecov.yml) excludes generated code.

To produce the same report locally:

```bash
$ dart test -p vm --coverage-path=/tmp/lcov.info .
```

## Pull Requests

* PRs should follow [Conventional Commits][]
* If the PR applies to a single package, then the package name, with the
  "google_cloud" prefix removed, should be included in the PR scope. For
  example, for a documentation changes to `package:google_cloud_storage`,
  `docs(storage): clarify retry logic`.

## Publishing Packages

Package publishing is automated using GitHub Actions and the shared
[ecosystem workflows](https://github.com/dart-lang/ecosystem).

### Pull Requests (Dry Run)
When a PR is opened or updated on `main`, the
[Publish workflow](.github/workflows/publish.yaml)
runs a dry-run check for all packages in the repository. It validates that
there are no issues that would prevent publishing to `pub.dev`
(`dart pub publish --dry-run`).

### Enabling Automated Publishing on pub.dev

Before GitHub Actions can publish a package to `pub.dev`, you must authorize
the GitHub repository on the `pub.dev` website. This configuration is derived
from the [official Dart documentation][automated-publishing-docs].

> [!NOTE]
> The **Admin** tab on `pub.dev` is only available for packages that have
> already been published. For a new package, the first version must be
> published manually before automated publishing can be configured.

1. **Ensure Permissions:** You must be an admin of the verified publisher that
   owns the package.
2. **Navigate to Package Admin:** Go to the **Admin** tab of the package on
   `pub.dev` (e.g., `https://pub.dev/packages/<package_name>/admin`).
3. **Enable GitHub Actions:** Locate the **Automated publishing** section and
   click **Enable publishing from GitHub Actions**.
4. **Configure Repository & Tags:**
   - **Repository:** Enter `googleapis/google-cloud-dart`.
   - **Tag pattern:** Because this is a monorepo, use a pattern matching the
     package-specific tag prefix: `<package_name>-v{{version}}` (e.g.,
     `google_cloud_storage-v{{version}}` or `google_cloud-v{{version}}`).
5. **Save:** Save the settings.

Once configured, `pub.dev` will authenticate and accept automated publishing
requests from GitHub Actions via OIDC whenever a matching git tag is pushed.

### Triggering a Release (Tagging)
To publish a package to `pub.dev`, a git tag matching the package name and
version must be created and pushed after the release PR merges.

#### Prerequisite: Temporary Repository Admin Access
Creating git tags or GitHub releases in `googleapis/google-cloud-dart` is
restricted by organization rulesets and requires temporary membership in the
[`cloud-sdk-repository-admin`][] GitHub team via
[go/cloud-sdk-googleapis#aod](http://go/cloud-sdk-googleapis#aod).

> [!TIP]
>
> Temporary [`cloud-sdk-repository-admin`][] access is valid for 8 hours and is
> granted to your GitHub account rather than a specific commit SHA. To minimize
> round-trips:
> 1. Open the release PR and comment `/gcbrun` to start integration tests.
> 2. Immediately start the
>    [go/cloud-sdk-googleapis#aod](http://go/cloud-sdk-googleapis#aod) request
>    to generate your approval URL.
> 3. Send your reviewer **both** the **Release PR URL** and the **approval URL**
>    in a single message so they can approve both in one pass. (If your coding
>    agent has an internal chat tool configured, it should offer to send this
>    message directly after your confirmation; otherwise, it should output a
>    copy-pasteable message with both links.)

Once the release PR is merged and your temporary repository admin access is
active, there are two ways to create the release tag:

#### Option A: Via the PR Comment UI (Recommended)
When a PR is created or updated with a version bump, the dry-run workflow
detects it and posts a summary comment on the PR.

1. Confirm that the release PR has been merged into `main`.
2. In the PR's health/publish summary comment, locate the packages table.
3. For any package ready to publish, click the pre-constructed **Publish** link
   in the table.
4. This opens GitHub's **Draft a new release** page with the correct tag name
   (`<package_name>-v<version>`), target branch (`main`), and release title
   already pre-filled.
5. Click **Publish release** in the GitHub UI to create the tag automatically.

This method is highly recommended as it avoids manual terminal execution and
prevents tag naming typos.

#### Option B: Manual Tagging (CLI)
Alternatively, you can create and push the release tag from your terminal.
Because PRs are squash-merged, always resolve the landed merge commit SHA on
`main` (`mergeCommit.oid`) rather than tagging a local pre-merge branch commit:

- **Tag Format:** `<package_name>-v<version>` (e.g., `google_cloud-v1.0.0` or
  `google_cloud_storage-v0.2.1`).
- **Publish Command:**
  ```bash
  MERGE_SHA=$(gh pr view <PR> --json mergeCommit --jq '.mergeCommit.oid')
  gh release create google_cloud_storage-v0.2.1 \
    --target "$MERGE_SHA" \
    --title "Release package:google_cloud_storage v0.2.1" \
    --notes "See CHANGELOG.md."
  ```

When this tag is pushed to GitHub, the workflow:
1. Identifies the target package based on the `<package_name>` prefix in the
   tag.
2. Uses OIDC authentication to securely publish the package directly to
   `pub.dev`.

> [!NOTE]
>
> - Do **not** bulk-push more than 3 `pkgs/*` tags in a single `git push`
>   (e.g., `git push --tags`): GitHub does not create `on: push: tags:` events
>   at all when more than 3 tags are pushed together, skipping `pub.dev`
>   publishing for every tag in that push. Use the PR comment **Publish** links
>   or run `gh release create` per package instead.
> - Packages with `publish_to: none` in their `pubspec.yaml` are
>   automatically ignored.
> - The `generated/` directory is explicitly excluded from publishing in this
>   repository (`ignore-packages: generated/**` in
>   [publish.yaml](.github/workflows/publish.yaml)). See
>   [`generated/RELEASING.md`](generated/RELEASING.md) for releasing generated
>   packages.
> - Version numbers ending with `-wip` (e.g., `1.2.3-wip`) are checked for
>   `CHANGELOG.md` agreement on PRs, but treated as work-in-progress (skipping
>   `dart pub publish --dry-run` and **Publish** links). Other pre-releases
>   (e.g., `1.2.3-dev`) are treated as publishable releases and will publish to
>   `pub.dev` if tagged.

## Maintainers

The ability to triage issues, merge PRs, and assign reviewers is limited to 
members of the [`cloud-sdk-dart-team`][] GitHub team.

Team members also have access to the [`dart-sdk-testing`][] Google Cloud
project, which is used for running integration tests.

PRs created by team members will automatically have Google Cloud integration
tests run for them. Team members can manually trigger Google Cloud integration
tests by commenting `/gcbrun` on the PR.

[Google Cloud Console]: https://console.cloud.google.com/
[Conventional Commits]: https://www.conventionalcommits.org/
[`cloud-sdk-dart-team`]: https://github.com/orgs/googleapis/teams/cloud-sdk-dart-team
[`cloud-sdk-repository-admin`]: https://github.com/orgs/googleapis/teams/cloud-sdk-repository-admin
[`dart-sdk-testing`]: https://console.cloud.google.com/welcome?project=dart-sdk-testing
[Firebase Emulators Suite]: https://firebase.google.com/docs/emulator-suite
[automated-publishing-docs]: https://dart.dev/tools/pub/automated-publishing#configuring-automated-publishing-from-github-actions-on-pub-dev
