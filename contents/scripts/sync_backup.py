#!/usr/bin/env python3
"""Atomic backup and restore helper for local.widget.textnote.transp.

Reads notePages directly from plasma-org.kde.plasma.desktop-appletsrc so note
contents never appear on process command lines or hit argv limits.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import tempfile
from pathlib import Path

PLUGIN_ID = "local.widget.textnote.transp"
APPLET_SECTION_RE = re.compile(r"^\[Containments\]\[\d+\](?:\[Applets\]\[\d+\])+$")
PAGE_BREAK_DELIM = "\n\n--- PAGE BREAK ---\n\n"
LEGACY_BACKUP_NAME = "plasma-custom-textnote-text.txt"
APPLETSRC_NAME = "plasma-org.kde.plasma.desktop-appletsrc"


def resolve_config_dir(override: str | None) -> Path:
    if override:
        return Path(override)
    xdg = os.environ.get("XDG_CONFIG_HOME")
    if xdg:
        return Path(xdg)
    return Path.home() / ".config"


def kconfig_unescape(value: str) -> str:
    """Decode KConfig INI string escapes without mutating literal UTF-8 text."""
    out: list[str] = []
    i = 0
    n = len(value)
    while i < n:
        ch = value[i]
        if ch == "\\" and i + 1 < n:
            nxt = value[i + 1]
            if nxt == "s":
                out.append(" ")
                i += 2
                continue
            if nxt == "t":
                out.append("\t")
                i += 2
                continue
            if nxt == "n":
                out.append("\n")
                i += 2
                continue
            if nxt == "r":
                out.append("\r")
                i += 2
                continue
            if nxt == "\\":
                out.append("\\")
                i += 2
                continue
            if nxt == "x" and i + 3 < n:
                raw_bytes = bytearray()
                j = i
                while j + 3 < n and value[j] == "\\" and value[j + 1] == "x":
                    hex_part = value[j + 2 : j + 4]
                    try:
                        raw_bytes.append(int(hex_part, 16))
                    except ValueError:
                        break
                    j += 4
                if raw_bytes:
                    out.append(raw_bytes.decode("utf-8", errors="replace"))
                    i = j
                    continue
        out.append(ch)
        i += 1
    return "".join(out)


def parse_appletsrc(path: Path) -> tuple[list[tuple[str, str]], dict[str, dict[str, str]]]:
    """Parse raw INI sections without configparser interpolation or bracket issues.

    Returns (textnote_instances, general_sections) where:
      - textnote_instances is [(applet_id, section_header), ...]
      - general_sections maps applet_section_header -> dict of General keys (raw values)
    """
    sections: dict[str, dict[str, str]] = {}
    current_section: str | None = None
    try:
        content = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return [], {}

    for line in content.splitlines():
        if line.startswith("[") and line.endswith("]"):
            current_section = line
            sections.setdefault(current_section, {})
        elif current_section is not None and "=" in line:
            key, val = line.split("=", 1)
            sections[current_section][key] = val

    instances: list[tuple[str, str]] = []
    general_map: dict[str, dict[str, str]] = {}
    for header, kvs in sections.items():
        if not APPLET_SECTION_RE.match(header):
            continue
        if kvs.get("plugin") != PLUGIN_ID:
            continue
        match = re.search(r"\[Applets\]\[(\d+)\]$", header)
        if not match:
            continue
        applet_id = match.group(1)
        instances.append((applet_id, header))
        gen_header = f"{header}[Configuration][General]"
        if gen_header in sections:
            general_map[header] = sections[gen_header]

    instances.sort(key=lambda item: int(item[0]))
    return instances, general_map


def is_legacy_owner(applet_id: str, instances: list[tuple[str, str]]) -> bool:
    if not instances:
        return True
    if len(instances) == 1:
        return instances[0][0] == applet_id
    return instances[0][0] == applet_id


def parse_pages_json(raw_value: str | None) -> list[str] | None:
    if not raw_value:
        return None
    unescaped = kconfig_unescape(raw_value)
    if not unescaped:
        return None
    try:
        parsed = json.loads(unescaped)
    except (json.JSONDecodeError, TypeError):
        return None
    if not isinstance(parsed, list) or len(parsed) == 0:
        return None
    return [str(p) if p is not None else "" for p in parsed]


def atomic_write(target: Path, data: str) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(
        dir=str(target.parent),
        prefix=f".{target.name}.tmp.",
    )
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8", newline="") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(tmp_name, target)
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def do_backup(config_dir: Path, applet_id: str, dry_run: bool) -> int:
    appletsrc = config_dir / APPLETSRC_NAME
    instances, general_map = parse_appletsrc(appletsrc)
    target_header = None
    for aid, header in instances:
        if aid == applet_id:
            target_header = header
            break

    if target_header is None:
        return 0

    general = general_map.get(target_header, {})
    pages = parse_pages_json(general.get("notePages"))
    if pages is None:
        # Never overwrite an existing backup if notePages is absent or invalid.
        return 0

    json_path = config_dir / f"plasma-custom-textnote-{applet_id}.json"
    json_payload = json.dumps(
        {"version": 1, "appletId": int(applet_id), "pages": pages},
        ensure_ascii=False,
        indent=2,
    )
    write_legacy = is_legacy_owner(applet_id, instances)
    legacy_path = config_dir / LEGACY_BACKUP_NAME
    legacy_payload = PAGE_BREAK_DELIM.join(pages)

    if dry_run:
        summary = {
            "dryRun": True,
            "appletId": int(applet_id),
            "pageCount": len(pages),
            "jsonTarget": str(json_path),
            "jsonBytes": len(json_payload.encode("utf-8")),
            "writeLegacy": write_legacy,
            "legacyTarget": str(legacy_path) if write_legacy else None,
            "legacyBytes": len(legacy_payload.encode("utf-8")) if write_legacy else 0,
        }
        print(json.dumps(summary))
        return 0

    atomic_write(json_path, json_payload)
    if write_legacy:
        atomic_write(legacy_path, legacy_payload)
    return 0


def do_restore(config_dir: Path, applet_id: str) -> int:
    json_path = config_dir / f"plasma-custom-textnote-{applet_id}.json"
    if json_path.is_file():
        try:
            payload = json.loads(json_path.read_text(encoding="utf-8"))
            pages = payload.get("pages") if isinstance(payload, dict) else None
            if isinstance(pages, list) and len(pages) > 0:
                clean_pages = [str(p) if p is not None else "" for p in pages]
                print(json.dumps({"source": "json", "pages": clean_pages}, ensure_ascii=False))
                return 0
        except (OSError, json.JSONDecodeError):
            pass

    appletsrc = config_dir / APPLETSRC_NAME
    instances, _ = parse_appletsrc(appletsrc)
    if not is_legacy_owner(applet_id, instances):
        print("{}")
        return 0

    legacy_path = config_dir / LEGACY_BACKUP_NAME
    if legacy_path.is_file():
        try:
            text = legacy_path.read_text(encoding="utf-8")
        except OSError:
            print("{}")
            return 0
        if text:
            if PAGE_BREAK_DELIM in text:
                pages = text.split(PAGE_BREAK_DELIM)
            elif "--- PAGE BREAK ---" in text:
                pages = [
                    part.strip("\r\n")
                    for part in text.split("--- PAGE BREAK ---")
                ]
            else:
                pages = [text]
            if pages:
                print(json.dumps({"source": "txt", "pages": pages}, ensure_ascii=False))
                return 0

    print("{}")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Sync textnote.transp backups atomically.")
    parser.add_argument("--applet-id", required=True, help="Numeric Plasma applet ID.")
    parser.add_argument("--mode", choices=("backup", "restore"), default="backup")
    parser.add_argument("--config-dir", default=None, help="Override XDG_CONFIG_HOME for testing.")
    parser.add_argument("--dry-run", action="store_true", help="Inspect actions without writing files.")
    args = parser.parse_args(argv)

    if not args.applet_id.isdigit():
        print("Invalid applet ID", file=sys.stderr)
        return 2

    config_dir = resolve_config_dir(args.config_dir)
    if args.mode == "restore":
        return do_restore(config_dir, args.applet_id)
    return do_backup(config_dir, args.applet_id, args.dry_run)


if __name__ == "__main__":
    raise SystemExit(main())
