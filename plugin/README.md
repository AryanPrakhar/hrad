# hrad agent plugin

A Claude Code plugin. Teaches the agent to run heavy commands (ffmpeg, melt, Whisper, big builds) through `hrad run --wait`,
and enforces it for the common media and model commands.

- Skill `heavy-jobs`: what counts as heavy, which flags to pick (`--max`, `--gpu`, `--need-disk`), how to read
  exit 75 (busy) versus a memory-cap kill, and when to check `hrad status`.
- PreToolUse hook on Bash: denies an unwrapped heavy command and replies with the wrapped form. Rules live in
  `hooks/heavy-commands.conf`; add your own in `~/.config/hrad/heavy-commands.conf`; `HRAD_HOOK=off`
  disables it. Needs `python3`. It is a guardrail for honest mistakes, not a sandbox: a script file that
  calls ffmpeg is not inspected.
- `/hrad`: shows and summarises `hrad status`.

Install:

    claude plugin marketplace add AryanPrakhar/hrad
    claude plugin install hrad@hrad

The plugin needs the `hrad` command on PATH. See the README at the repository root for install steps.

This plugin, its skill and its hook are source-available under the PolyForm Small Business License 1.0.0,
like the rest of hrad. See the LICENSE file at the repository root.
