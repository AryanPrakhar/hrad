<!-- SPDX-License-Identifier: PolyForm-Small-Business-1.0.0 -->
<!-- Paste this section into AGENTS.md (Codex, Cursor, Aider, other agents) on a machine with hrad installed. -->

## Heavy jobs: always use hrad

Several agents share this Linux machine. Start every heavy command through `hrad`, never directly:
ffmpeg (beyond `-version`), melt or Kdenlive renders, Whisper and other model loads, large release builds,
full test suites, or anything likely to use more than ~1 GB of RAM or all cores for over a minute.
`ffprobe`, `mediainfo` and small tests are fine as they are.

    hrad run --wait [--max GB] [--gpu] [--need-disk GB:DIR] -- <command...>

- `--wait` queues behind other jobs in order. `--max` is the job's hard memory cap (about 1.5x the
  expected use). `--gpu` for hardware encoding (vaapi, nvenc, qsv, CUDA): one GPU job at a time.
  `--need-disk` refuses to start when DIR has less free space.
- Wrap a pipeline or compound command once: `hrad run --wait -- bash -c '...'`.
- Run long jobs in the background with output to a log file; queue time counts against tool timeouts.
- Exit 75: busy, retry with `--wait`. Exit 137 with "hrad: killed by memory cap": raise `--max` once or
  lighten the job. Exit 73: not enough disk. Exit 69 or 78: tell the user.
- A job that seems stuck may be paused by the guard: run `hrad status` before killing anything.
- Never run a heavy command unwrapped because the queue is busy.
