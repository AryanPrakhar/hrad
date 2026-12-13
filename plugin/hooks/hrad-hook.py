#!/usr/bin/env python3
# SPDX-License-Identifier: PolyForm-Small-Business-1.0.0
"""PreToolUse hook: deny heavy Bash commands not wrapped in `hrad run`."""
import json
import os
import re
import shlex
import shutil
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_RULES = os.path.join(HERE, "heavy-commands.conf")
USER_RULES = os.path.join(
    os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"),
    "hrad", "heavy-commands.conf")
# Bounds bash -c recursion; deeper nesting is unbounded and allowed uninspected.
MAX_DEPTH = 4
# Bounds parsed characters; text above this is allowed uninspected.
MAX_COMMAND_CHARS = 100_000

SHELLS = {"bash", "sh", "zsh", "dash", "ksh"}
# wrapper -> (options that take a separate value, positional args before the command)
WRAPPERS = {
    "sudo": ({"-u", "-g", "-h", "-p", "-C", "-D", "-r", "-t", "-U", "--user", "--group"}, 0),
    "doas": ({"-u", "-C"}, 0),
    "env": ({"-u", "-C", "--unset", "--chdir"}, 0),
    "nice": ({"-n", "--adjustment"}, 0),
    "ionice": ({"-c", "-n", "-p", "--class", "--classdata"}, 0),
    "timeout": ({"-s", "-k", "--signal", "--kill-after"}, 1),
    "time": ({"-f", "-o", "--format", "--output"}, 0),
    "stdbuf": ({"-i", "-o", "-e"}, 0),
    "xargs": ({"-I", "-n", "-P", "-L", "-d", "-a", "-E", "-s", "--max-procs", "--max-args", "--delimiter", "--arg-file"}, 0),
    "parallel": ({"-j", "-S", "--jobs", "--sshlogin", "--joblog", "--results"}, 0),
    "chrt": (set(), 1),
    "taskset": (set(), 1),
    "flock": ({"-w", "-E", "--timeout", "--conflict-exit-code"}, 1),
    "watch": ({"-n", "--interval"}, 0),
    "systemd-run": ({"-p", "-E", "-u", "-M", "--unit", "--slice", "--property", "--setenv", "--machine", "--description", "--working-directory"}, 0),
    "systemd-inhibit": ({"--what", "--who", "--why", "--mode"}, 0),
    "nohup": (set(), 0), "command": (set(), 0), "exec": (set(), 0),
    "builtin": (set(), 0), "setsid": (set(), 0), "caffeinate": (set(), 0),
}
RUNNERS = {"uv", "poetry", "pipenv", "pdm", "hatch", "rye", "conda", "mamba", "micromamba", "pixi"}
RUNNER_VALUE_OPTS = {"-n", "-p", "--name", "--prefix", "--with", "--python", "-e", "--env", "--environment"}
ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
HEREDOC = re.compile(r"<<-?\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\1")
GPU_HINT = re.compile(r"vaapi|nvenc|_qsv|qsv_|_amf|-hwaccel|vulkan|cuda", re.I)


def load_rules():
    rules = []
    for path in (DEFAULT_RULES, USER_RULES):
        try:
            with open(path, encoding="utf-8") as fh:
                lines = fh.read().splitlines()
        except OSError:
            continue
        for n, line in enumerate(lines, 1):
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            kind, _, pattern = line.partition(" ")
            if kind not in ("allow", "block") or not pattern.strip():
                print(f"hrad hook: {path}:{n}: expected 'allow REGEX' or 'block REGEX'", file=sys.stderr)
                continue
            try:
                rules.append((kind, re.compile(pattern.strip())))
            except re.error as err:
                print(f"hrad hook: {path}:{n}: bad regex: {err}", file=sys.stderr)
    return rules


def strip_heredocs(text):
    """Drop heredoc bodies: they are data written to files, not commands."""
    out, lines, i = [], text.split("\n"), 0
    while i < len(lines):
        out.append(lines[i])
        ends = [m.group(2) for m in HEREDOC.finditer(lines[i])]
        i += 1
        for word in ends:
            while i < len(lines) and lines[i].strip() != word:
                i += 1
            i += 1
    return "\n".join(out)


def tokenize(text):
    lex = shlex.shlex(text, posix=True, punctuation_chars=";&|()<>\n")
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    try:
        return list(lex)
    except ValueError:
        return [tok for line in text.split("\n") for tok in (line.split() + ["\n"])]


def segments(tokens):
    seg, skip_next = [], False
    for tok in tokens:
        if skip_next:
            skip_next = False
            continue
        if "<" in tok or ">" in tok:
            skip_next = True
            continue
        if tok and all(c in ";&|()\n" for c in tok):
            if seg:
                yield seg
            seg = []
            continue
        seg.append(tok)
    if seg:
        yield seg


def skip_options(args, value_opts):
    i = 0
    while i < len(args) and args[i].startswith("-") and args[i] != "-":
        if args[i] == "--":
            return i + 1
        i += 2 if args[i] in value_opts else 1
    return i


def heavy_in_segment(tokens, rules, depth):
    i = 0
    while i < len(tokens) and ASSIGNMENT.match(tokens[i]):
        i += 1
    while i < len(tokens):
        prog, args = os.path.basename(tokens[i]), tokens[i + 1:]
        if prog == "hrad":
            if args[:1] == ["run"]:
                return []
            return heavy_in_segment(args[args.index("--") + 1:], rules, depth) if "--" in args else []
        if prog in SHELLS:
            for j, arg in enumerate(args):
                if arg.startswith("-") and not arg.startswith("--") and "c" in arg[1:]:
                    return heavy_in_command(args[j + 1], rules, depth + 1) if j + 1 < len(args) else []
            return []
        if prog == "find":
            for j, arg in enumerate(args):
                if arg in ("-exec", "-execdir", "-ok", "-okdir"):
                    return heavy_in_segment(args[j + 1:], rules, depth)
            return []
        if prog in RUNNERS and args[:1] in (["run"], ["exec"]):
            i += 2 + skip_options(args[1:], RUNNER_VALUE_OPTS)
            continue
        if prog == "command" and any(a in ("-v", "-V") for a in args[:1]):
            return []
        if prog in WRAPPERS:
            value_opts, positional = WRAPPERS[prog]
            j = skip_options(args, value_opts)
            if prog == "env":
                while j < len(args) and ASSIGNMENT.match(args[j]):
                    j += 1
            i += 1 + j + positional
            continue
        text = " ".join([prog] + args)
        verdict = None
        for kind, pattern in rules:
            if pattern.search(text):
                if kind == "allow":
                    return []
                verdict = text
        return [verdict] if verdict else []
    return []


def heavy_in_command(command, rules, depth=0):
    if depth > MAX_DEPTH:
        return []
    found = []
    for seg in segments(tokenize(strip_heredocs(command))):
        found += heavy_in_segment(seg, rules, depth)
    return found


def suggestion(command, hits):
    flags = "--wait"
    if any(GPU_HINT.search(h) for h in hits):
        flags += " --gpu"
    tokens = tokenize(strip_heredocs(command.strip()))
    single = len(hits) == 1 and len(list(segments(tokens))) == 1 and not any(
        "<" in t or ">" in t for t in tokens) and os.path.basename(tokens[0]) == hits[0].split()[0]
    body = command.strip() if single else "bash -c " + shlex.quote(command.strip())
    return f"hrad run {flags} -- {body}"


def decide(command, rules):
    hits = heavy_in_command(command[:MAX_COMMAND_CHARS], rules)
    if not hits:
        return None
    lines = [
        f"Blocked by hrad: `{hits[0][:120]}` is a heavy job and must run through hrad "
        "so parallel agents cannot exhaust RAM. Run it as:",
        "  " + suggestion(command, hits),
        "Add --max GB (its memory cap), --need-disk GB:DIR for outputs, --gpu for hardware encoding. "
        "Long jobs: use run_in_background. Exit 75 = busy (retry or keep --wait); "
        "137 with 'killed by memory cap' = raise --max. Check `hrad status`.",
    ]
    if not shutil.which("hrad"):
        lines.append("hrad is not on PATH: install it (see the hrad README) before retrying.")
    return "\n".join(lines)


def main():
    rules = load_rules()
    if len(sys.argv) == 3 and sys.argv[1] == "--check":
        reason = decide(sys.argv[2], rules)
        print("block" if reason else "allow")
        if reason:
            print(reason, file=sys.stderr)
        return 0
    if os.environ.get("HRAD_HOOK", "").lower() in ("off", "0", "false"):
        return 0
    try:
        payload = json.load(sys.stdin)
    except (ValueError, OSError):
        print("hrad hook: unreadable hook payload; allowing", file=sys.stderr)
        return 0
    if not isinstance(payload, dict) or payload.get("tool_name") != "Bash":
        return 0
    tool_input = payload.get("tool_input")
    command = tool_input.get("command") if isinstance(tool_input, dict) else None
    if not isinstance(command, str):
        return 0
    reason = decide(command, rules)
    if reason:
        json.dump({"hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": reason,
        }}, sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main())
