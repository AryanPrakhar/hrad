---
name: heavy-jobs
description: Run memory-, CPU- or GPU-heavy commands (ffmpeg, melt/Kdenlive renders, Whisper or other model loads, big builds, full test suites) through `hrad run --wait` so parallel agents cannot exhaust RAM and crash the desktop. Use before starting any render, transcode, transcription, model load, large build or long test run, and when a command exits 75 or 137.
---

# Heavy jobs go through hrad

Several agents share this machine. A heavy command started directly can push the whole system into
the kernel OOM killer, which kills the user's apps (and other agents) and not just your job. `hrad`
runs each job in a capped cgroup, queues jobs one after another, and pauses background work when the
desktop runs short. It only protects jobs that go through it.

## What counts as heavy

- Video and audio: `ffmpeg` (anything beyond `-version`/`-h`), `melt` (Kdenlive render scripts), `kdenlive_render`, `HandBrakeCLI`, `x264`/`x265`/`SvtAv1EncApp`, `blender -b` renders.
  Recipes for each are in the hrad repository's `docs/recipes.md`.
- Speech and models: `whisper`, `whisperx`, `whisper-ctranslate2` and other faster-whisper commands, `python -m whisper`, `demucs`, `llama-cli`, any script that loads a model of 1 GB or more.
- Builds and tests: release builds of large projects (`cargo build --release`, `make -j`, `ninja`, `gradle`), full test suites, anything you expect to use more than ~1 GB or all cores for more than a minute.
- Not heavy: `ffprobe`, `mediainfo`, `ffmpeg -version`, short unit tests on one file, `ls`, `git`.

A PreToolUse hook blocks the common media and model commands when they are not wrapped and replies with
the wrapped form. Builds and tests are not blocked by default: wrap them yourself when they are large.

## How to run one

```bash
hrad run --wait [--max GB] [--gpu] [--need-disk GB[:DIR]] -- <command...>
```

- Always pass `--wait`: it queues in order behind other jobs. Without it, a busy slot exits 75 at once.
- `--max GB`: the job's memory cap. Pick about 1.5x what you expect: 1080p ffmpeg transcode 1-2, 4K melt
  render 3-4, Whisper small/medium 2-3, large-v3 5+. The cap is a hard limit: over it, the job is killed,
  not the desktop.
- `--gpu`: the job uses the hardware encoder or GPU (`*_vaapi`, `*_nvenc`, `*_qsv`, `-hwaccel`, CUDA). Only one
  `--gpu` job runs at a time.
- `--need-disk GB:DIR`: the job writes big outputs to DIR. hrad refuses to start (exit 73) when DIR has
  less free space, so a render does not fail at 95% with a full disk.
- `--timeout SEC`: stop waiting in the queue after SEC seconds (exit 75).
- Compound commands and pipelines: wrap the whole thing once, `hrad run --wait -- bash -c '...'`. Do not
  wrap two parts of one pipeline separately: the second waits for the first's slot and the pipe deadlocks.

Your Bash tool has a timeout. Anything that may take longer than about two minutes, including time spent
queued, goes in the background (`run_in_background: true`) with output to a log file, for example:

```bash
hrad run --wait --max 4 --need-disk 20:renders -- melt project.mlt -consumer avformat:renders/out.mp4 > renders/out.log 2>&1
```

## Reading the result

| Exit | Meaning | Do |
| --- | --- | --- |
| 0 / other | the job's own exit status | as usual |
| 75 | busy: slot or GPU taken, queue not empty, or not enough free RAM to start; or `--timeout` passed | retry later with `--wait`; do not start the command unwrapped |
| 137 + `hrad: killed by memory cap` | the job hit its `--max` or the background slice cap | raise `--max` once, or lighten the job (lower resolution, smaller model, fewer threads) |
| 137 without that line | killed from outside (timeout, user) | check `hrad status` |
| 73 | not enough disk for `--need-disk` | free space or choose another DIR; tell the user |
| 69 / 78 | the system cannot run hrad, or an option needs a cgroup controller that is not delegated | show the message to the user; do not work around it by running unwrapped |

A job that seems stuck may be paused, not hung: the guard freezes background jobs while the desktop is
short of memory and resumes them later. Check before killing anything:

```bash
hrad status
```

It shows free RAM, pressure, running jobs with their memory, the queue, and `background: PAUSED` when the
guard has frozen jobs. Do not stop the guard or resume jobs yourself unless the user asks.

## Never

- Never run a heavy command unwrapped because the queue is busy, or to get around the hook.
- Never start several heavy jobs at once; queue them with `--wait` one after another.
- Never raise `--max` above about half of total RAM, and never set `MemoryHigh`.
- Never start the user's editor yourself; `hrad kdenlive` is for the user.
