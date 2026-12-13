# Contributing to hrad

Thanks for helping. Bug reports, recipes for other editors and tools, and fixes are all welcome.

## Contributor License Agreement

hrad is source-available under the PolyForm Small Business License 1.0.0, and its author may also sell
commercial licenses to larger companies. To keep that possible, every contribution needs a signed Contributor
License Agreement (CLA) before it can be merged. When you open your first pull request, a bot will ask you to
sign. It takes one click.

## Before you open a pull request

- Run `shellcheck` on any shell file you change.
- Run `tests/smoke.sh`. It needs a Linux desktop session with systemd and cgroup v2. It only creates and
  removes its own throwaway units, so it does not touch your real hrad jobs.
- Keep `bin/hrad` a single bash script with no dependencies beyond systemd and util-linux.
- For a new hook rule, add a matching allow and block case to `tests/smoke.sh`.
