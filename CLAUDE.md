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

## Dependencies

Newest stable version. If the newest is blocked, ask the user before pinning an older line.

## Commits

Conventional Commits.
