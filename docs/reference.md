# hrad reference

Everything the [README](../README.md) leaves out: options, settings, internals and limits.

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
| `--io-max RATE[:PATH]` | Read and write bandwidth cap on PATH's block device, e.g. `50M` (10^6 bytes/s). PATH defaults to the current directory and must be on a local disk, not tmpfs or a network mount. Needs the io controller. |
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
session. It read a throttled render as the session being in trouble and started killing cgroups in it,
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
  fixes this. It takes effect at your next login: until then `hrad doctor` warns and the options still
  exit 78.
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
| systemd-oomd | Kills whole cgroups on sustained pressure or swap use. | Same reactive model; fed by soft-limit throttling, it kills unrelated apps. hrad avoids feeding it pressure (see above) and keeps working with it enabled. |
| [task-spooler](https://viric.name/soft/ts/) (`ts`) | Job queue with N slots. | No memory, CPU or I/O caps, no pause under pressure, no GPU lock, no agent integration. |
| `flock` | Mutual exclusion on a file. | hrad uses flock for its locks, and adds first-in first-out order, caps, a guard and preflight checks. |
| [nq](https://github.com/leahneukirchen/nq) | Tiny queue built on flock and files. | Same idea of a queue, but without resource control, the guard or agent integration. |
| `systemd-run --scope -p MemoryMax=…` | One capped job. | This is what hrad runs underneath. hrad adds the queue, the shared slice budget, the guard and the rules agents follow. |
