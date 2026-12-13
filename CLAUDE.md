## Where things are

- **Build plan** (Step 0, Pillar A shell, Pillar B game, gates): `ARCHITECTURE.md` §16.
- **Coding standards**, read before writing or reviewing code: `CODING_STANDARDS.md`.
- **Writing Zig:** `docs/agents/zig-0.17.md` (std changes older Zig knowledge gets wrong).
- **Writing web code:** `docs/agents/solid-2.md` (Solid 2, not Solid 1).
- **Domain words:** `GLOSSARY.md`; decisions in `docs/adr/`. See `docs/agents/domain.md`.
- **Issues:** GitHub Issues via `gh`. See `docs/agents/issue-tracker.md`.

## Checks

`scripts/check.sh` runs every gate (CI runs the same). Run it before committing; the pre-commit
hook runs `scripts/check.sh --fast`.

A linked worktree's `.zig-cache` is a symlink to the main checkout's (`scripts/hooks/post-checkout`).
If a build fails on a corrupt cache, `rm .zig-cache` in the worktree: the next build makes its own.

## Dependencies

Newest stable version. If the newest is blocked, ask the user before pinning an older line.

## Commits

Conventional Commits. The commit title is the changelog line: release-please builds `CHANGELOG.md`,
release notes and the version bump (shown in the site footer) from the commit titles that land on
`main`, including those inside merged branches.

- Only `feat:` (minor bump) and `fix:` (patch bump) reach the changelog. Everything else
  (`chore`, `docs`, `refactor`, `test`, merge commits) is hidden. `feat!:` or a `BREAKING CHANGE:`
  footer is a major bump; avoid it before 1.0.
- Write the title for testers and players, not developers: "feat: place trailing followers by hand",
  not "feat: add placeFollowers handler". Imperative, lowercase, no trailing period.
- Never edit `CHANGELOG.md`, the `.version` in `build.zig.zon`, or `.release-please-manifest.json`
  by hand; the release PR owns them.
