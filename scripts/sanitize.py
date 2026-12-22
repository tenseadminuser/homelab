#!/usr/bin/env python3
"""Sanitize homelab configs and docs before they enter the PUBLIC repo.

Two modes:
  sanitize.py SRC_DIR DEST_DIR         Copy every text file from SRC_DIR into DEST_DIR
                                       (same relative paths), replacing private values
                                       with placeholders. Re-checks the output and exits 1
                                       if anything private is still there.
  sanitize.py --check FILE [FILE ...]  Exit 1 if any file still contains something private.
                                       Used by the pre-commit hook. Never prints the value.

Private literals you want replaced (DDNS name, personal email, tokens...) live OUTSIDE
the repo in ~/.config/homelab-sanitize/secrets.map (override with $HOMELAB_SECRETS_MAP).
Format, one per line:   literal value => <PLACEHOLDER>
Lines starting with # are ignored. Matching is case-insensitive.

Standard library only, so it runs with plain `python3 -I`.
"""
import argparse
import ipaddress
import os
import re
import sys
from pathlib import Path

MAP_PATH = Path(os.environ.get(
    "HOMELAB_SECRETS_MAP",
    Path.home() / ".config" / "homelab-sanitize" / "secrets.map"))

# Public IPs that are fine to publish (well-known public DNS resolvers).
ALLOWED_PUBLIC_IPS = {"1.1.1.1", "1.0.0.1", "8.8.8.8", "8.8.4.4",
                      "9.9.9.9", "149.112.112.112"}
ALLOWED_EMAIL = re.compile(
    r"(@users\.noreply\.github\.com|@example\.(com|org|net)|@localhost)$", re.I)

IPV4 = re.compile(
    r"(?<![\d.])((?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3})(?!\.?\d)")
# WireGuard keys: 32 bytes base64 = 43 chars + "=". Covers RouterOS (public-key="...")
# and wg-quick (PublicKey = ...) styles.
WG_KEY = re.compile(
    r'(?i)((?:public|private|preshared)-?key\s*=\s*"?)'
    r'([A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=)')
DDNS = re.compile(r"\b[a-z0-9]{6,20}\.sn\.mynetname\.net\b", re.I)
EMAIL = re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b")
# Keep the vendor half of a MAC (useful), hide the device-specific half.
MAC = re.compile(r"\b([0-9A-Fa-f]{2}(?::[0-9A-Fa-f]{2}){2})(?::[0-9A-Fa-f]{2}){3}\b")
# key=value / key: value lines whose key looks secret (config files only, not .md).
SECRET_KV = re.compile(
    r"(?im)^(\s*[\w.-]*(?:password|passwd|secret|token|api[_-]?key|private[_-]?key|psk)"
    r"[\w.-]*\s*[=:]\s*)(?!<)(\S.*)$")
# RouterOS export header: timestamp, software id, model, serial number.
ROUTEROS_HEADER = re.compile(r"^#.*(by RouterOS|software id|serial number|model =)", re.I)


def is_public_ip(text):
    try:
        ip = ipaddress.IPv4Address(text)
    except ValueError:
        return False
    if text in ALLOWED_PUBLIC_IPS:
        return False
    # Documentation ranges are fine as examples.
    for net in ("192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24"):
        if ip in ipaddress.IPv4Network(net):
            return False
    return ip.is_global


def load_map():
    """Return [(compiled_regex, placeholder)], longest literal first."""
    if not MAP_PATH.exists():
        print(f"WARNING: {MAP_PATH} not found; only generic rules will run.", file=sys.stderr)
        return []
    if MAP_PATH.stat().st_mode & 0o077:
        print(f"WARNING: {MAP_PATH} is readable by others. Run: chmod 600 {MAP_PATH}",
              file=sys.stderr)
    pairs = []
    for raw in MAP_PATH.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        literal, _, placeholder = line.partition("=>")
        literal, placeholder = literal.strip(), placeholder.strip() or "<REDACTED>"
        if len(literal) < 4:
            print(f"WARNING: skipping map entry shorter than 4 chars ({placeholder})",
                  file=sys.stderr)
            continue
        pairs.append((literal, placeholder))
    pairs.sort(key=lambda p: len(p[0]), reverse=True)
    return [(re.compile(re.escape(lit), re.I), ph) for lit, ph in pairs]


def is_text(path):
    try:
        chunk = path.read_bytes()[:8192]
    except OSError:
        return False
    if b"\0" in chunk:
        return False
    try:
        chunk.decode("utf-8")
    except UnicodeDecodeError:
        return False
    return True


def sanitize_text(text, rel, literals):
    text = text.replace("\r\n", "\n")  # RouterOS over SSH sends CRLF

    if rel.suffix == ".rsc":
        lines = text.split("\n")
        while lines and (ROUTEROS_HEADER.match(lines[0]) or lines[0].strip() == "#"):
            lines.pop(0)
        text = "\n".join(lines)

    if "containers" in rel.parts and rel.suffix == ".conf":
        # Drop snapshot sections ([snapname] ...) — only the live config matters.
        text = re.split(r"(?m)^\[[^\]]+\]\s*$", text, maxsplit=1)[0].rstrip() + "\n"

    text = DDNS.sub("<DDNS_HOSTNAME>", text)
    for rx, ph in literals:
        text = rx.sub(ph, text)

    text = WG_KEY.sub(lambda m: m.group(1) + "<WG_KEY_REDACTED>", text)
    text = IPV4.sub(lambda m: "<PUBLIC_IP>" if is_public_ip(m.group(1)) else m.group(1), text)
    text = EMAIL.sub(lambda m: m.group(0) if ALLOWED_EMAIL.search(m.group(0)) else "<EMAIL>",
                     text)
    text = MAC.sub(lambda m: m.group(1) + ":XX:XX:XX", text)
    if rel.suffix.lower() not in (".md", ".markdown"):
        text = SECRET_KV.sub(lambda m: m.group(1) + "<REDACTED>", text)
    return text


def findings(text, literals):
    """Yield (line_no, reason). Never yields the private value itself."""
    for no, line in enumerate(text.splitlines(), 1):
        for rx, ph in literals:
            if rx.search(line):
                yield no, f"private literal from secrets.map (would become {ph})"
        if WG_KEY.search(line):
            yield no, "WireGuard key"
        if DDNS.search(line):
            yield no, "MikroTik DDNS hostname"
        for m in IPV4.finditer(line):
            if is_public_ip(m.group(1)):
                yield no, "public IPv4 address"
        for m in EMAIL.finditer(line):
            if not ALLOWED_EMAIL.search(m.group(0)):
                yield no, "email address"


def check(paths, literals):
    bad = 0
    for p in map(Path, paths):
        if not p.is_file() or not is_text(p):
            continue
        for no, reason in findings(p.read_text(encoding="utf-8"), literals):
            print(f"{p}:{no}: {reason}")
            bad += 1
    if bad:
        print(f"\n✗ {bad} finding(s). Run sanitize, or edit the file to use a placeholder.",
              file=sys.stderr)
    return 1 if bad else 0


def copy_tree(src, dest, literals):
    src, dest = Path(src).resolve(), Path(dest).resolve()
    if not src.is_dir():
        sys.exit(f"Source folder not found: {src}")
    written = []
    for path in sorted(src.rglob("*")):
        if not path.is_file():
            continue
        rel = path.relative_to(src)
        if not is_text(path):
            print(f"SKIP (binary — never goes in the public repo): {rel}", file=sys.stderr)
            continue
        out = dest / rel
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(sanitize_text(path.read_text(encoding="utf-8"), rel, literals),
                       encoding="utf-8")
        written.append(out)
        print(f"sanitized  {rel}")
    print()
    return check(written, literals)


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true", help="only scan the given files")
    ap.add_argument("paths", nargs="+")
    args = ap.parse_args()
    literals = load_map()
    if args.check:
        sys.exit(check(args.paths, literals))
    if len(args.paths) != 2:
        ap.error("copy mode needs exactly SRC_DIR DEST_DIR")
    sys.exit(copy_tree(args.paths[0], args.paths[1], literals))


if __name__ == "__main__":
    main()
