# AGENTS.md

How to work in **docker-nginx-ng**: an nginx image on Alpine with TLS and ACME built
in, published as `jschnabel/nginx-ng` and on ghcr.io.

## Hard rules

Without the maintainer's explicit approval:

1. Never push to `main` or `dev`. Every change is a pull request into `dev` from a
   `feature|fix|chore|docs|test/<name>` branch.
2. Never merge or approve a pull request.
3. Never change repository settings, secrets or rulesets.
4. Never add a dependency, rewrite history or force-push.
5. Never hand-push a `v*` tag. The pipeline creates it.

Never publish to `jschnabel/nginx`. It belongs to the predecessor and still has users.

No secret, key or personal detail goes into a file. An unfixed critical or high
vulnerability goes to the maintainer, never into a commit, pull request or issue.

## Working here

- Reply to the maintainer in German. What is committed is in English.
- `dev` takes finished work only: what is on it is tested and released. To try out an
  unfinished feature, run the *CI* workflow on its branch with `image` ticked; it
  publishes a test image to ghcr.io.
- Verify before writing, and say in the pull request what was verified.
- A version number has one home. Prose names the file that holds it.
- User-visible changes get an entry under `## [Unreleased]` in `CHANGELOG.md`. The
  release scripts parse its headings.

## Checks

| What | Command |
|---|---|
| Image and all TLS modes | `bash scripts/integration-test.sh` |
| Shell | `shellcheck --severity=warning scripts/*.sh application/entrypoint.sh application/config/scripts/*.sh` |
| Package lock | `bash scripts/apk-lock.sh check` |
| Version ordering | `python3 scripts/test-release-version.py` |

`.github/workflows/` runs these, and Hadolint, Actionlint, Semgrep and Trivy. Only
`Source gate`, `Image gate` and `Security gate` are required; never rename them.

## Packages

`apk-packages.txt` is what the image asks for, `apk-packages.lock` is what it gets.
Alpine deletes a version when it publishes the next one, so a build that fails with
"Locked versions not available" needs `bash scripts/apk-lock.sh update`.
`.github/workflows/apk-lock.yml` does this every 12 hours and merges by itself when the gates
are green. A new Alpine branch is a pull request the maintainer merges.

## Releases

How a release is made, and which ones happen by themselves, is in
[`docs/releasing.md`](docs/releasing.md).

## Pipeline standard

The pipeline follows [pipeline-template](https://github.com/joshua-schnabel/pipeline-template);
names and deviations are in `.github/pipeline-profile.yml`. After every release,
whenever `standard:` there is more than 30 days behind pipeline-template's `main`, and
when the maintainer says the standard changed, run the `pipeline-sync` skill. It
proposes one pull request and moves the marker.
