---
description: Show hrad status (RAM, pressure, running and queued heavy jobs, guard)
allowed-tools: Bash(hrad status:*)
---

## hrad status

!`hrad status 2>&1 || echo "hrad is not installed or failed (exit $?)"`

## Your task

Summarise the status above in at most five lines: free RAM and pressure, which jobs are running and queued,
whether the guard has paused background jobs, and any OOM kills. If something needs action (a paused
slice, a queue behind a stuck job, hrad missing), say what to do. Do not run other commands.
