#!/usr/bin/env python3
"""Convert Flowseal zapret-discord-youtube (Windows, winws2) strategies to macOS nfqws2 configs.

Usage: convert-flowseal.py <flowseal-repo-dir> <output-dir>

Output:
  <out>/strategies/<id>.conf   one nfqws2 argument per line, placeholders @BASE@ and @LISTS@
  <out>/strategies.tsv         id <TAB> title <TAB> tcp-ports <TAB> udp-ports
  <out>/bin/*.bin              fake packet samples
  <out>/lua/blobs.lua, extra Flowseal lua files
  <out>/default-lists/*.txt    domain and IP lists
"""
import os
import re
import shlex
import shutil
import sys

SRC, OUT = sys.argv[1], sys.argv[2]

# Windows-only options: dropped, ports are kept for the macOS firewall rule
WIN_ONLY = ("--wf-tcp-out=", "--wf-udp-out=", "--wf-tcp-empty=", "--wf-raw", "--wf-l3=")
# Game filter is off by default in Flowseal; "12" is their "disabled" dummy port.
# YouTube WS needs incoming packets, which the macOS interceptor does not see -> disabled.
VARS = {
    "%GameFilter%": "12", "%GameFilterTCP%": "12", "%GameFilterUDP%": "12",
    "%YoutubeWSOptions%": "", "%YoutubeWSProfile%": "",
}


def strategy_id(title):
    s = title.lower().replace("(", "").replace(")", "")
    s = re.sub(r"[^a-z0-9]+", "-", s).strip("-")
    return s


def clean_ports(text):
    ports = [p for p in text.split(",") if p and p != "12"]
    return ",".join(ports)


def parse_bat(path):
    raw = open(path, encoding="utf-8", errors="replace").read().replace("\r", "")
    m = re.search(r'winws2\.exe"(.*)', raw, re.S)
    if not m:
        return None
    body = m.group(1)
    # join cmd line continuations
    body = re.sub(r"\^\s*\n", " ", body)
    body = body.split("\n", 1)[0]
    for k, v in VARS.items():
        body = body.replace(k, v)
    body = body.replace('"%LISTS%', '"@LISTS@/').replace("%LISTS%", "@LISTS@/")
    body = body.replace('"%LUA%', '"@BASE@/lua/').replace("%LUA%", "@BASE@/lua/")
    body = body.replace('"%BIN%', '"@BASE@/bin/').replace("%BIN%", "@BASE@/bin/")
    if "%" in body:
        raise ValueError(f"{path}: unknown variable left: {re.findall(r'%[^% ]+%', body)}")
    return shlex.split(body)


def split_profiles(tokens):
    head, profiles, cur = [], [], None
    for t in tokens:
        if cur is None and not (t.startswith("--template") or t.startswith("--name") or t.startswith("--filter")):
            head.append(t)
            continue
        if cur is None:
            cur = []
        if t == "--new":
            profiles.append(cur)
            cur = []
        else:
            cur.append(t)
    if cur:
        profiles.append(cur)
    return head, profiles


def is_dead_profile(p):
    # profile whose only filter was the disabled game-filter port
    for t in p:
        if t in ("--filter-tcp=", "--filter-udp=", "--filter-tcp=12", "--filter-udp=12"):
            return True
    return False


SPECIAL = set(' \t"\'()|&;<>$`*?[]{}~#\\')


def quote(t):
    """nfqws2 reads the config with wordexp(): shell-like, so special chars must be quoted"""
    if not any(c in SPECIAL for c in t):
        return t
    if "'" not in t:
        k, sep, v = t.partition("=") if t.startswith("--") else ("", "", t)
        return f"{k}{sep}'{v}'"
    raise ValueError(f"cannot quote token: {t}")


def main():
    strat_dir = os.path.join(OUT, "strategies")
    os.makedirs(strat_dir, exist_ok=True)
    rows = []
    for name in sorted(os.listdir(SRC)):
        if not (name.startswith("general") and name.endswith(".bat")):
            continue
        title = name[:-4]
        tokens = parse_bat(os.path.join(SRC, name))
        if tokens is None:
            continue
        tcp = udp = ""
        kept = []
        for t in tokens:
            if t.startswith("--wf-tcp-out="):
                tcp = clean_ports(t.split("=", 1)[1])
            elif t.startswith("--wf-udp-out="):
                udp = clean_ports(t.split("=", 1)[1])
            elif t.startswith(WIN_ONLY):
                continue
            else:
                kept.append(t)
        head, profiles = split_profiles(kept)
        profiles = [p for p in profiles if p and not is_dead_profile(p)]
        lines = [quote(t) for t in head]
        for i, p in enumerate(profiles):
            if i:
                lines.append("--new")
            lines.extend(quote(t) for t in p)
        sid = strategy_id(title)
        with open(os.path.join(strat_dir, sid + ".conf"), "w") as f:
            f.write("\n".join(lines) + "\n")
        rows.append((sid, title, tcp, udp))

    # "general" first, the rest in natural order
    def order(r):
        nums = re.findall(r"\d+", r[0])
        return (r[0] != "general", re.sub(r"\d+", "", r[0]), int(nums[0]) if nums else 0)
    rows.sort(key=order)
    with open(os.path.join(OUT, "strategies.tsv"), "w") as f:
        for r in rows:
            f.write("\t".join(r) + "\n")

    os.makedirs(os.path.join(OUT, "bin"), exist_ok=True)
    for b in os.listdir(os.path.join(SRC, "bin")):
        if b.endswith(".bin"):
            shutil.copy(os.path.join(SRC, "bin", b), os.path.join(OUT, "bin", b))
    os.makedirs(os.path.join(OUT, "lua"), exist_ok=True)
    for l in os.listdir(os.path.join(SRC, "lua")):
        # zapret-lib / zapret-antidpi come from zapret2 itself (must match the engine)
        if l.endswith(".lua") and l not in ("zapret-lib.lua", "zapret-antidpi.lua"):
            data = open(os.path.join(SRC, "lua", l), "rb").read().replace(b"\r\n", b"\n")
            open(os.path.join(OUT, "lua", l), "wb").write(data)
    os.makedirs(os.path.join(OUT, "default-lists"), exist_ok=True)
    # Flowseal keeps the full IP list as ipset-all.txt.backup when IPSet is off; ship the full one
    full = os.path.join(SRC, "lists", "ipset-all.txt.backup")
    if os.path.exists(full):
        data = open(full, "rb").read().replace(b"\r\n", b"\n")
        open(os.path.join(OUT, "default-lists", "ipset-all.txt"), "wb").write(data)
    for l in os.listdir(os.path.join(SRC, "lists")):
        if l == "ipset-all.txt" and os.path.exists(full):
            continue
        if l.endswith(".txt"):
            data = open(os.path.join(SRC, "lists", l), "rb").read().replace(b"\r\n", b"\n")
            open(os.path.join(OUT, "default-lists", l), "wb").write(data)
    # test targets (used by "Тест стратегий" in the app)
    t = os.path.join(SRC, "utils", "targets.txt")
    if os.path.exists(t):
        data = open(t, "rb").read().replace(b"\r\n", b"\n")
        open(os.path.join(OUT, "targets.txt"), "wb").write(data)
    print(f"converted {len(rows)} strategies")


main()
