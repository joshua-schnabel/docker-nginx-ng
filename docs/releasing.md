# Releasing

```text
dev ──▶ release/vX.Y.Z ──PR, merge commit──▶ main ──▶ image, tag vX.Y.Z ──▶ GitHub Release
 ▲                                                                              │
 └──────────── release/prepare-after-vX.Y.Z: main back into dev ◀───────────────┘
```

The version comes from the topmost `## [x.y.z]` heading in `CHANGELOG.md` and from
nowhere else. Never push a `v*` tag by hand.

## By hand

Actions → *Release (dispatch)* → *Run workflow* on `main`, and choose patch, minor or
major. The workflow stamps the changelog and opens the pull request into `main`, which
merges by itself once the gates are green. Nothing else is left to do.

## The first release

GitHub offers the button only for a workflow that is on `main` already. So the first
release is a pull request made by hand:

1. Branch `release/v2.0.0` from `dev`.
2. In `CHANGELOG.md`, rename `## [Unreleased]` to `## [2.0.0] - YYYY-MM-DD`. At the
   bottom, point `[Unreleased]:` at `…/docker-nginx-ng/compare/v2.0.0...HEAD` and add
   `[2.0.0]:` with `…/docker-nginx-ng/releases/tag/v2.0.0` below it.
3. Open the pull request into `main` and merge it with a merge commit.

From the merge on everything runs as in any other release. Afterwards, import the tag
ruleset of the pipeline standard with the release app as its only bypass.

## By themselves

| When | What |
|---|---|
| Fridays | a patch release, if only packages or the base image's digest moved on `dev` |
| Within hours | the same, if `dev` fixes a known vulnerability the published image still has |

`scripts/auto-release-check.sh` decides, and its log says what a release waits for.
Anything in `application/` or `nginx/`, another Alpine branch or a change to
`apk-packages.txt` needs the button.

**Changes to `.github/`, `.claude/` and `scripts/` ride along** in such a release. An
update of one of GitHub's own actions, merged by itself on `dev`, so reaches the
workflows on `main` that hold credentials without anybody having read it. The pipeline
standard accepts this, and this project took it over on 2027-01-02.

## When something fails

| What failed | What to do |
|---|---|
| A gate on the release pull request | Fix it on `dev`, close the pull request, delete its branch, start again |
| `ci.yml` on `main`, before the tag | Rerun the failed jobs |
| `release.yml` | Rerun it, or start it by hand with the tag. A published Release cannot be changed any more |
| The pull request back into `dev` | Resolve it by hand as the error says. The release itself is complete |

`watchdog.yml` reports all of this in one issue labelled `watchdog`, assigned to the
repository owner.
