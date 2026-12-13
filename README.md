<p align="center"><img src="assets/logo.svg" alt="hrad logo: a fort, half cobalt, half amber" width="160"></p>

<h1 align="center">hrad</h1>

<p align="center">🏰 Render, transcribe and run AI agents without freezing your Linux machine. Queues heavy jobs,
hard-caps memory/CPU/IO, pauses instead of killing, and keeps your editor smooth. Works with ffmpeg, Kdenlive,
Blender, Whisper and Claude Code.</p>

*hrad: Czech for castle. Your jobs live inside the walls; your desktop stays safe outside.*

I edit travel vlogs on a 14 GB laptop, with Claude Code sessions doing the grunt work around me: one cuts
reels, one transcribes with Whisper, one renders the 4K timeline. One afternoon two agents each started
something heavy while the render was running. RAM ran out and the kernel OOM killer stepped in, but it did
not pick the jobs. It killed the Claude app, Firefox and the render. Everything I had open was gone, and the
agents had no idea they had caused it.

The fix started as a 135-line script for that one edit. It ran heavy jobs in capped cgroups, one at a time,
and paused them when the desktop ran short. It worked, with one gap: an agent that skipped the script and ran
`ffmpeg` directly could still take the machine down. Telling agents to use the script was not enough.

hrad is that script, made general. It comes with a Claude Code skill that teaches agents to use it, and a
hook that stops them when they forget.

## For video editors

You don't need any AI agents to get something out of hrad.

- **Start an export, keep cutting.** Exports you start with `hrad run` get their own walled-off space with
  a memory limit. If one grows too big, only that export stops. Your editor, your browser and everything
  else stay open.
- **Exports wait their turn.** Queue a render, a batch of hardware encodes and a subtitle run, and they go
  one after another instead of all at once.
- **Pause, not crash.** When your machine runs low on memory, background exports pause and pick up again
  when things calm down. Nothing is lost.
- **Your editor gets priority.** `hrad kdenlive` opens Kdenlive in its own protected space. Exports
  queued with `hrad run` get a smaller share of the CPU, so scrubbing stays smooth. Renders started from
  Kdenlive's own render dialog share Kdenlive's space instead, so queue big exports with `hrad run`.

This held up on the laptop from the story above. A 4K melt render hit its memory limit and was stopped,
alone. Kdenlive and the rest of the desktop stayed up.

<!-- TODO: demo GIF. Show a render running, RAM climbing, hrad pausing the render, and the editor still smooth.
     Record a real run; do not mock one up. Put it in assets/demo.gif and embed it here. -->

```bash
hrad kdenlive project.kdenlive                                          # the editor, protected
hrad run --wait --max 4 --need-disk 20:renders -- melt render.mlt       # a Kdenlive render script
hrad run --wait --gpu --max 2 -- ffmpeg -vaapi_device /dev/dri/renderD128 -i in.mov -vf format=nv12,hwupload -c:v h264_vaapi out.mp4
hrad run --wait --max 6 -- blender -b scene.blend -o //renders/frame_#### -a
hrad run --wait --max 2 -- whisper-ctranslate2 talk.wav --model small --output_format srt
```

More in [docs/recipes.md](docs/recipes.md): Kdenlive tips, VAAPI and NVENC encodes, Blender renders,
Whisper and faster-whisper subtitles.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/AryanPrakhar/hrad/main/install.sh | bash
```

Or, from a clone, run `./install.sh`. Either way, one bash script is installed to `~/.local/bin/hrad` and
`hrad doctor` runs. Then start the guard for this login session:

```bash
hrad guard start
```

For Claude Code, add the plugin. It brings a skill, a hook and the `/hrad` status command:

```bash
claude plugin marketplace add AryanPrakhar/hrad
```

```bash
claude plugin install hrad@hrad
```

For Codex, Cursor and other agents that read `AGENTS.md`, paste
[integrations/AGENTS.md](integrations/AGENTS.md) into your project's `AGENTS.md`.

## How it fits together

```
agent A ─┐                                ┌─ hrad-bg.slice  (28% RAM, CPUWeight 20, frozen under pressure)
agent B ─┼─ hrad run --wait ─ FIFO queue ─┤    └─ job scope  (--max, --cpu-quota, --io-max, OOM score +900)
you    ──┘       │                        └─ hrad-fg.slice  (38% RAM: your editor via hrad kdenlive / hrad app)
                 └─ slot lock, GPU lock, free-RAM and free-disk checks
hrad guard: freezes the background slice when free RAM or pressure crosses a line, thaws it after
```

## Use

| Command | What it does |
| --- | --- |
| `hrad run [options] -- CMD` | Runs CMD as a background job: capped, queued, low priority. |
| `hrad kdenlive [FILE...]` | Opens Kdenlive in the foreground slice with `MLT_AVFORMAT_THREADS=2`. |
| `hrad app [--max GB] -- CMD` | Runs any other interactive app in the foreground slice, with no queue. |
| `hrad status` | Shows free RAM, pressure, slices, running jobs, the queue, the guard, and the top memory users. |
| `hrad guard start` / `stop` | Starts or stops the guard as a user service. `hrad guard` runs it in the foreground. |
| `hrad doctor` | Checks the system: Linux, cgroup v2, systemd user session, delegated controllers, PSI. |
| `hrad reset [--force]` | Stops the guard, unfreezes, and removes the slices and their runtime settings. Refuses while jobs or apps run; `--force` kills them. |

`run` options:

| Option | Effect |
| --- | --- |
| `--wait` | Queue first-in first-out until a slot is free. Without it, a busy slot exits 75 at once. |
| `--timeout SEC` | With `--wait`, give up after SEC seconds (exit 75). |
| `--max GB` | Hard memory cap for this job (`MemoryMax`). Over it, the job is killed, not your desktop. |
| `--gpu` | Also take the GPU lock, so two hardware-encode (VAAPI, NVENC, QSV) jobs never overlap. |
| `--need-disk GB[:PATH]` | Refuse to start (exit 73) unless GB are free on PATH (default `.`). |
| `--cpu-quota PCT` | `CPUQuota`, e.g. `200` = at most two cores. |
| `--cpus LIST` | `AllowedCPUs`, e.g. `2-7`. Needs the cpuset controller. |
| `--io-max RATE[:PATH]` | Read and write bandwidth cap on PATH's block device, e.g. `50M`. Needs the io controller. |
| `--name NAME` | Names the job's scope, as shown in `status`. |

Exit codes: the job's own status, or 64 usage, 69 system not supported, 73 not enough disk, 75 busy (retry
later), 78 an option needs a cgroup controller that is not delegated. 137 together with an
`hrad: killed by memory cap` line means the job went over its cap.

### Settings

All settings are environment variables, read on every call (`guard start` passes them to the service).

| Variable | Default | Meaning |
| --- | --- | --- |
| `HRAD_PREFIX` | `hrad` | Names the slices, guard and locks. Use different prefixes for separate setups. |
| `HRAD_SLOTS` | `1` | Background jobs that may run at once. |
| `HRAD_BG_MAX` / `HRAD_FG_MAX` | `28%` / `38%` | Memory cap of the background and foreground slices. |
| `HRAD_JOB_SWAP`, `HRAD_BG_SWAP`, `HRAD_FG_SWAP` | `256M`, `512M`, `1G` | Swap caps. |
| `HRAD_BG_CPU_WEIGHT` / `HRAD_BG_IO_WEIGHT` | `20` / `20` | Background share under contention (the default for everything else is 100). |
| `HRAD_RESERVE_CPUS` | `0` | Keep the first N cores for the desktop (`AllowedCPUs=N-last`). |
| `HRAD_BG_CPUS` | unset | Explicit `AllowedCPUs` for the background slice. |
| `HRAD_HEADROOM_MB`, `HRAD_DEFAULT_JOB_GB` | `1500`, `2` | A job starts only when available RAM is at least `--max` (or the default) plus the headroom. |
| `HRAD_PAUSE_MB` / `HRAD_RESUME_MB` | `3000` / `4500` | Guard: pause below, resume above this much available RAM. |
| `HRAD_PAUSE_MEM_PSI` / `HRAD_RESUME_MEM_PSI` | `8` / `2` | Guard: memory pressure, `some avg10` percent. |
| `HRAD_PAUSE_CPU_PSI` / `HRAD_RESUME_CPU_PSI` | `0` (off) / `10` | Guard: CPU pressure. |
| `HRAD_PAUSE_IO_PSI` / `HRAD_RESUME_IO_PSI` | `0` (off) / `5` | Guard: I/O pressure. |
| `HRAD_PSI_SOURCE` | `/proc/pressure` | Where PSI is read: `/proc/pressure` or a cgroup directory. |
| `HRAD_MIN_PAUSE_S`, `HRAD_GUARD_INTERVAL` | `10`, `2` | Minimum pause length; seconds between checks. |

CPU and I/O pressure are off by default. System-wide CPU and I/O pressure includes the stalls of the
background jobs themselves, so a render at full tilt would pause itself every few seconds. To use them, point
the guard at the cgroup your desktop apps live in. Then the guard sees only how much your apps are suffering:

```bash
HRAD_PSI_SOURCE=/sys/fs/cgroup/user.slice/user-$UID.slice/user@$UID.service/app.slice \
HRAD_PAUSE_CPU_PSI=40 HRAD_PAUSE_IO_PSI=30 hrad guard start
```

## How it works

- **Slices.** `hrad-fg.slice` and `hrad-bg.slice` are transient systemd user slices with hard `MemoryMax`
  caps as a share of RAM. Each job runs in its own scope under the background slice, made by
  `systemd-run --user --scope`, with its own optional `MemoryMax`, `CPUQuota`, `AllowedCPUs` and I/O
  bandwidth caps. Jobs also get `choom -n 900`, `nice 10` and `ionice -c3`, so if the kernel must kill
  something, it picks a job, not your browser.
- **Queue.** `run --wait` takes a numbered ticket and waits until it is first in line. Then it takes a slot
  lock with `flock`. With `--gpu`, it also takes the GPU lock. The job inherits the lock file descriptors,
  so the kernel releases the locks when the job and its wrapper exit, even after a crash. Tickets of
  processes that died while waiting are swept away. Without `--wait`, a busy slot or a non-empty queue exits
  75, so a job never jumps the queue.
- **Admission.** A job starts only when available RAM covers its cap plus headroom, and, with
  `--need-disk`, when the output disk has room. These are point-in-time checks, not reservations.
- **Guard.** `hrad guard` polls available RAM and PSI every 2 s. When a threshold trips, it writes `1` to the
  background slice's `cgroup.freeze` (the cgroup v2 freezer). Jobs stop where they are, with nothing killed.
  They thaw once every resume condition holds and the minimum pause has passed. The guard runs as a
  64 MB-capped user service. An `ExecStopPost` thaws the slice even if the guard itself is killed.
- **Cap kills.** When a job exits 137 and the slice's `memory.events` shows a new `oom_kill`, hrad says the
  job was killed by its memory cap. An agent can then tell "too big" apart from "busy" (75).

### The MemoryHigh lesson

The first version also set `MemoryHigh` slightly under `MemoryMax`, which is the textbook advice. Over the
soft limit the kernel throttles the cgroup and reclaims its memory, which shows up as memory pressure.
systemd-oomd watches that pressure. On Ubuntu and Fedora it is on by default and acts on the whole user
session. It read the throttled render as the session being in trouble and started killing cgroups in it,
which were unrelated apps. The safety valve caused the crash it was meant to prevent.

So hrad sets only hard caps (`MemoryMax`) and always sets `MemoryHigh=infinity`. A job over its cap gets
OOM-killed inside its own scope, quickly and locally, and the rest of the session never sees sustained
pressure from it. Slowing down is the guard's job: the freezer stops a job without the reclaim storms that
throttling causes.

## Honest limits

- **Linux only.** It needs cgroup v2 (the unified hierarchy), a systemd user session, and the memory
  controller delegated to it (the default on current distros). `hrad doctor` checks all of this.
- **It protects only jobs routed through it.** Anything started some other way is invisible to the queue
  and caps. The guard can only pause what is in the background slice. The hook catches common commands
  typed into Claude Code's Bash tool. It does not see a script file that calls ffmpeg, other tools, or
  agents without the plugin. It is a guardrail against honest mistakes, not a sandbox.
- **Pausing stops growth, it does not free memory.** A frozen job keeps its RAM. Without swap, the guard
  only buys time and stops things from getting worse. The hard caps do the protecting.
- **I/O and cpuset controllers are often not delegated.** Ubuntu (as tested) delegates only
  `cpu memory pids` to user sessions. Then `IOWeight` is skipped, and `--io-max` and `--cpus` fail with
  exit 78. The error message includes a one-time sudo drop-in (`Delegate=cpu cpuset io memory pids`) that
  fixes this.
- **The queue is strictly first-in first-out.** A `--gpu` job waiting for the GPU also holds back non-GPU
  jobs behind it.
- **Locks follow file descriptors.** A daemon that a job forks and leaves running keeps the slot until it
  exits.
- **Cap-kill messages are per slice.** With `HRAD_SLOTS` above 1, the "killed by memory cap" line counts
  kills in the whole background slice, so it can blame the wrong job when two run at once.
- **The GPU lock is advisory.** Only hrad `--gpu` jobs honour it, and it does not manage VRAM.
- **Builds and test suites are not blocked by default.** They share the slot with renders, so a quick
  build would wait behind a 40-minute render. The skill tells agents to wrap big ones. Uncomment the build
  rules in `heavy-commands.conf` to enforce it.

## Compared with

| Tool | What it does | How hrad differs |
| --- | --- | --- |
| [earlyoom](https://github.com/rfjakob/earlyoom) | Kills the biggest process when free RAM gets low. | hrad prevents and pauses instead of choosing a victim afterwards. Running earlyoom alongside it is fine: jobs carry a high OOM score, so they are chosen first. |
| systemd-oomd | Kills whole cgroups on sustained pressure or swap use. | Same reactive model, and it is what killed unrelated apps here. hrad avoids feeding it pressure (see above) and keeps working with it enabled. |
| [task-spooler](https://viric.name/soft/ts/) (`ts`) | Job queue with N slots. | No memory, CPU or I/O caps, no pause under pressure, no GPU lock, no agent integration. |
| `flock` | Mutual exclusion on a file. | hrad uses flock for its locks, and adds first-in first-out order, caps, a guard and preflight checks. |
| [nq](https://github.com/leahneukirchen/nq) | Tiny queue built on flock and files. | Same idea of a queue, but without resource control, the guard or agent integration. |
| `systemd-run --scope -p MemoryMax=…` | One capped job. | This is what hrad runs underneath. hrad adds the queue, the shared slice budget, the guard and the rules agents follow. |

## Repository

- `bin/hrad`: the tool (bash, shellcheck-clean).
- `plugin/`: the Claude Code plugin (skill `heavy-jobs`, Bash PreToolUse hook, `/hrad` command).
- `integrations/AGENTS.md`: instructions for agents without skills.
- `docs/recipes.md`: Kdenlive, ffmpeg hardware encodes, Blender, Whisper.
- `examples/`: batch scripts for hardware encodes, Blender renders and Whisper.
- `tests/smoke.sh`: end-to-end tests against the real systemd user manager under a throwaway prefix.

```bash
tests/smoke.sh
```

## License

hrad is source-available under the [PolyForm Small Business License 1.0.0](LICENSE). The Claude Code plugin,
skill and hook in `plugin/` are under the same license.

- **Free** for individuals, creators, and companies with fewer than 100 people and less than $1M in yearly
  revenue (the license gives the exact definition).
- **Larger companies** need a commercial license. Open an issue, or get in touch through the
  [GitHub profile](https://github.com/AryanPrakhar).

Contributions are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md); contributions need a signed CLA.
