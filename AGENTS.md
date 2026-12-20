# FlightSim

## Match the work to the request

Choose checks by what changed. Reuse passing results and existing tools. Keep routine output quiet.

- **Docs, comments or values** — Check the diff and relevant constraints only.
- **Routine art** — Aim for under 60 seconds. Reuse selected artwork. Check shared users, dimensions and packing. Run the focused asset validator once.
- **Logic** — Fix the shared rule. Cover the failure and another case with the same inputs. Never hard-code exceptions. Use source data and leave unknown facts unknown.
- **Visual review** — Only launch, render or capture when explicitly requested. Use existing tools, fixed views and one pass over the requested examples.

Find owners in [ARCHITECTURE.md](ARCHITECTURE.md) as needed. Update only entries whose feature, contract, location or check changed.

## On-demand guides

Read only the guides relevant to the requested work. For a build or test run, go directly to the needed target.

- [Modules, configuration, JSON, math and state](guides/code.md)
- [Strings, locales and localized messages](guides/localization.md)
- [Screen layout, controls, HUD and shops](guides/screens.md)
- [Textures, meshes and ship attachments](guides/art.md)
- [Code checks, builds, installs and releases](guides/checks.md)

## Commits

Inspect one scoped diff and run `git diff --check -- <paths>`. Commit only your work. Use an imperative sentence-case subject without a prefix and a body explaining what changed and why. Keep each commit to one logical change.
