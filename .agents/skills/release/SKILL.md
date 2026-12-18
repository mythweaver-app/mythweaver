---
name: release
description: Cut a Mythweaver release. Bump the version in a "Release vX.Y.Z" change, add a signed tag, wait for the Release workflow, rewrite the GitHub release notes and draft a Discord announcement. Use when asked to bump the version, tag, or prepare or publish a release.
---

# Releasing Mythweaver

A release is one jj change described exactly `Release vX.Y.Z` that only bumps version numbers. It
carries a signed annotated tag `vX.Y.Z`. Pushing the tag runs the `Release` workflow, which tests,
builds the images and creates the GitHub release. Afterwards the notes are rewritten by hand and a
Discord post is drafted.

**Never push without the user's sign-off.** Prepare everything locally, report, and wait.

## 1. Pick the version

- Find the previous release tag: `git tag -l 'v*' --sort=-v:refname | head -1`.
- List what changed since then: `jj log -r 'vPREV..main' --no-graph -T 'commit_id.short(12) ++ " " ++ description ++ "\n---\n"'`.
- Use semver from the Conventional Commit types: below 1.0, any `feat` or breaking (`!`) change
  raises the minor version; from 1.0, breaking changes raise the major version and `feat` the minor.
  If there are only fixes, raise the patch version. Confirm the number with the user if they didn't give one.

## 2. Make the release change

1. Start from `main`. If `@` is empty and sits on `main`, use it. Otherwise run `jj new main`.
2. Bump `version:` in the root `mix.exs`. This is the one version that matters: the Release
   workflow's `check-version` job fails when the tag differs from it.
3. `docs_site/mix.exs` has its own version, which no code reads. Bump it only when the docs site
   itself changed in a way worth marking (v0.2.0 did, for the version switcher). Otherwise leave it,
   and say which you chose.
4. Nothing else goes in this change: no changelog file, no lock files, no fixes. `assets/package.json`
   and `docs_site/assets/package.json` have no version field. Any other `0.x.y` match is a dependency
   requirement or a docs example.
5. Set the description: `jj describe -m "Release vX.Y.Z"`. It must be exactly that text, with no
   Conventional Commit prefix and no body.
6. Run `jj new` so later work doesn't land in the release change.

## 3. Tag it

Use the same form as earlier tags: annotated, GPG-signed, with the bare tag name as the message
(check with `git for-each-ref refs/tags/vPREV --format='%(contents)'`).

```bash
c=$(jj log -r @- --no-graph -T commit_id)   # the release change, after `jj new`
git tag -s vX.Y.Z -m vX.Y.Z "$c"
git tag -v vX.Y.Z                          # expect "Good signature"
jj git import
```

## 4. Hand off for sign-off

Report the change id, commit id, diff stat and tag. Tell the user how to publish it, and run these
yourself only if they ask:

```bash
jj bookmark set main -r <release change id>
jj git push                    # pushes main
git push origin vX.Y.Z         # jj does not push tags; this starts the Release workflow
```

## 5. Watch the Release workflow

- Run `gh run list --workflow Release --limit 1`, then
  `gh run watch <id> --exit-status` (in the background, with no timeout limit; it takes about 15 minutes).
- The jobs are `check-version` and `test`, then `image-build` (amd64 and arm64), `image-merge`
  (semver tags plus `latest`), then `github-release`. That last job creates the release with
  generated notes, the release `compose.yml` and tarballs. The `Docs` workflow runs again after a
  successful Release, so the docs site's root switches to the new release.
- If `test` fails, read the failure (`gh run view <id> --log-failed`) before doing anything else.
  A known flaky test is `NotificationsHookTest` "a page reports its focus…": it checks a Registry
  entry right after stopping the page, before the entry is removed. If the failure is a flake like
  that, `gh run rerun <id> --failed`. If it is real, stop and ask: a fix means a new commit, moving
  the tag and force-pushing it.

## 6. Rewrite the release notes

Write the notes while CI runs, and apply them once the release exists.

- Sources are the commit messages from step 1 (read the bodies: they explain what changed for the
  user) and the issue each one fixes (`Fixes #N`, `Closes #N`).
- **Only changes users notice.** Leave out `chore`, `ci`, `build`, `test`, `refactor` and tooling,
  readme or agent-instruction changes, the release commit itself, and fixes for bugs that never
  shipped in a release. A `docs:` change that alters the published docs site does count.
- Every entry gives its 12-character commit id and issue number, e.g. `(51c8db09a560, #13)`.
- Start with `## Highlights` (the 3–5 biggest features, a bold lead sentence each). Then use one of
  two layouts for the rest; ask the user which if they haven't said:
  - **By area:** a section per area (`## Chat`, `## AI providers`, `## Documentation`, …).
  - **Flat list:** one `## Bugs and other changes` section listing every user-facing commit that
    isn't a `feat` or `docs` change, each entry led by its area in bold (`- **Chat:** …`) and
    grouped by area. Fixes shown under Highlights are listed here too, so the list is complete on
    its own. Check it against the history: every commit id from step 1 that isn't excluded above
    appears once.
- End with `## Known limits` if any commit lists some. Name controls by their visible UI labels in
  bold, as `docs/` does.
- Keep GitHub's generated `**Full Changelog**: …/compare/vPREV...vX.Y.Z` line at the end.
- **Before publishing, have the user review the notes manually.** Give them the draft's path or
  full text, point out entries you were unsure about (e.g. fixes that may be for bugs that never
  shipped), and wait for their approval or edits. Don't run `gh release edit` until they sign off.

```bash
gh release edit vX.Y.Z --notes-file notes.md     # only after the user has approved the notes
gh release view vX.Y.Z --json url,isDraft,isPrerelease
```

## 7. Draft the Discord announcement

Give the user a fenced Markdown block to paste. It must stay under Discord's 2,000-character
message limit (check with `wc -m`).

- Title line `# Mythweaver vX.Y.Z is out`, then the release URL
  `<https://github.com/mythweaver-app/mythweaver/releases/tag/vX.Y.Z>`.
- `## Highlights`: the same headline features as the notes, written casually, one or two lines each.
- `## Also new`: one line per smaller change, without commit ids.
- The image: `ghcr.io/mythweaver-app/mythweaver:X.Y.Z` (or `latest`).
- End with a line inviting bug reports on GitHub or in the channel.
- Mention that wrapping the URL in `<…>` stops Discord's link preview.
