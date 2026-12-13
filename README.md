<p align="center"><img src="assets/logo.svg" alt="hrad logo: a fort, half cobalt, half amber" width="160"></p>

<h1 align="center">hrad</h1>

<p align="center">🏰 Run renders, transcriptions and AI agents without freezing your Linux machine.</p>

*hrad*: Czech for castle. Your jobs live inside the walls; your desktop stays safe outside.

- **Queue:** heavy jobs run one at a time, in order, instead of all at once.
- **Caps:** jobs run under hard memory/CPU/IO limits. If it blows up, only that job dies.
- **Pause, not kill:** when RAM runs low, background jobs freeze and resume later. Nothing is lost.
- **Agents play nice:** a Claude Code plugin teaches agents to use hrad and blocks them when they forget.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/AryanPrakhar/hrad/main/install.sh | bash
hrad guard start
```

Needs Linux with systemd and cgroup v2; `hrad doctor` checks your system.

## Use

```bash
hrad run --wait --max 4 -- ffmpeg -i in.mov out.mp4   # queued, capped at 4 GB
hrad run --wait -- blender -b scene.blend -a          # waits its turn
hrad kdenlive project.kdenlive                        # your editor, protected
hrad status                                           # what's running, queued, paused
```

## AI agents

```bash
claude plugin marketplace add AryanPrakhar/hrad
claude plugin install hrad@hrad
```

For Codex, Cursor and other agents, paste [integrations/AGENTS.md](integrations/AGENTS.md) into your `AGENTS.md`.

## Docs

- [docs/reference.md](docs/reference.md): all options, settings, exit codes, how it works, limits
- [docs/recipes.md](docs/recipes.md): Kdenlive, hardware encodes, Blender, Whisper

## License

Source-available under the [PolyForm Small Business License 1.0.0](LICENSE): free for individuals and
companies under 100 people and $1M revenue. Larger companies need a commercial license; open an issue.
Contributions need a CLA, see [CONTRIBUTING.md](CONTRIBUTING.md).
