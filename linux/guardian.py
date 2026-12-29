#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Linux-to-Windows Dual Boot Guardian contributors
"""Manage a configured UEFI boot priority. No writes without --apply."""
import argparse
import dataclasses
import json
import os
import re
import shutil
import subprocess
import sys
import uuid
from pathlib import Path

VERSION = "0.1.0"
DEFAULT_CONFIG = Path("/etc/dual-boot-guardian/config.json")
EFI = shutil.which("efibootmgr", path="/usr/sbin:/usr/bin:/sbin:/bin") or "/usr/bin/efibootmgr"
NUM = re.compile(r"^[0-9A-Fa-f]{4}$")
PATH = re.compile(r"^\\EFI\\[^\r\n()]+\.efi$", re.I)


@dataclasses.dataclass(frozen=True)
class Entry:
    number: str
    active: bool
    partition_guid: str | None
    loader_path: str | None
    description: str


@dataclasses.dataclass(frozen=True)
class Firmware:
    order: tuple[str, ...]
    current: str | None
    entries: tuple[Entry, ...]


def bootnum(value):
    if not isinstance(value, str) or not NUM.fullmatch(value):
        raise ValueError(f"Invalid boot number: {value!r} (expected four hex digits)")
    return value.upper()


def parse_firmware(output: str) -> Firmware:
    order_match = re.search(r"^BootOrder:\s*([0-9a-fA-F,]+)\s*$", output, re.M)
    if not order_match:
        raise ValueError("Missing or invalid BootOrder; refusing to write")
    order = tuple(bootnum(x) for x in order_match.group(1).split(","))
    current_match = re.search(r"^BootCurrent:\s*([0-9a-fA-F]{4})\s*$", output, re.M)
    current = bootnum(current_match.group(1)) if current_match else None
    entries = []
    for line in output.splitlines():
        match = re.match(r"^Boot([0-9a-fA-F]{4})(\*)?\s+(.*)$", line)
        if not match:
            continue
        number, active, body = match.groups()
        disk = re.search(r"HD\(\d+,GPT,([0-9a-fA-F-]{36}),", body, re.I)
        path = re.search(r"(\\EFI\\[^\r\n()]*?\.efi)", body, re.I)
        gpt = str(uuid.UUID(disk.group(1))) if disk else None
        loader = path.group(1) if disk and path else None
        description = re.split(r"\t|\s+HD\(|\s+PciRoot\(", body, maxsplit=1)[0].strip()
        entries.append(Entry(number.upper(), bool(active), gpt, loader, description))
    return Firmware(order, current, tuple(entries))


def read_firmware() -> Firmware:
    raw = subprocess.check_output([EFI, "-v"], text=True, env={**os.environ, "LC_ALL": "C"})
    return parse_firmware(raw)


def selector(value: dict) -> dict:
    if not isinstance(value, dict):
        raise ValueError("A selector must be an object")
    partition = str(uuid.UUID(value["partition_guid"]))
    path = value["loader_path"]
    if not isinstance(path, str) or not PATH.fullmatch(path):
        raise ValueError("Expected an absolute EFI loader path under \\EFI\\")
    result = {"partition_guid": partition, "loader_path": path}
    if "number_hint" in value:
        result["number_hint"] = bootnum(value["number_hint"])
    return result


def validate_config(raw: dict) -> dict:
    if not isinstance(raw, dict) or type(raw.get("schema_version")) is not int or raw["schema_version"] != 1:
        raise ValueError("Unsupported configuration schema")
    if not isinstance(raw.get("linux"), list) or not raw["linux"]:
        raise ValueError("Choose at least one Linux loader")
    linux = [selector(x) for x in raw["linux"]]
    windows = selector(raw["windows"])
    if windows["loader_path"].lower() != r"\efi\microsoft\boot\bootmgfw.efi":
        raise ValueError("Windows selector must identify Windows Boot Manager")
    identities = [(x["partition_guid"], x["loader_path"].casefold()) for x in linux + [windows]]
    if len(identities) != len(set(identities)):
        raise ValueError("Duplicate selectors, or Linux and Windows select the same entry")
    return {"schema_version": 1, "linux": linux, "windows": windows}


def select_entry(fw: Firmware, target: dict) -> Entry | None:
    matches = [e for e in fw.entries if e.active and e.partition_guid == target["partition_guid"]
               and e.loader_path and e.loader_path.casefold() == target["loader_path"].casefold()]
    if not matches:
        return None
    rank = {n: i for i, n in enumerate(fw.order)}
    return min(matches, key=lambda e: (rank.get(e.number, len(rank)), e.number))


def plan(fw: Firmware, config: dict) -> tuple[str, ...]:
    linux = [e.number for target in config["linux"] if (e := select_entry(fw, target)) is not None]
    if not linux:
        raise ValueError("No active configured Linux loader found; refusing to change BootOrder")
    windows = select_entry(fw, config["windows"])
    preferred = linux + ([windows.number] if windows else [])
    return tuple(dict.fromkeys(preferred + list(fw.order)))


def configure(fw: Firmware, linux_numbers: list[str], windows_number: str) -> dict:
    def from_number(number):
        number = bootnum(number)
        e = next((e for e in fw.entries if e.number == number), None)
        if e is None or not e.active or not e.partition_guid or not e.loader_path:
            raise ValueError(f"Boot{number} is not an active GPT EFI file entry")
        return {"partition_guid": e.partition_guid, "loader_path": e.loader_path, "number_hint": number}
    return validate_config({"schema_version": 1, "linux": [from_number(n) for n in linux_numbers],
                            "windows": from_number(windows_number)})


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", action="version", version=VERSION)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("discover", help="List UEFI boot entries (read-only)")
    c = sub.add_parser("configure", help="Export configuration for both operating systems (read-only firmware)")
    c.add_argument("--linux", nargs="+", required=True, metavar="BOOTNUM", help="Linux primary followed by optional fallbacks")
    c.add_argument("--windows", required=True, metavar="BOOTNUM")
    c.add_argument("--output", type=Path, required=True)
    p = sub.add_parser("check", help="Show desired boot order; optionally repair")
    p.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    p.add_argument("--apply", action="store_true", help="Write BootOrder after validating configured entries")
    args = parser.parse_args(argv)
    try:
        fw = read_firmware()
        if args.command == "discover":
            print("BootCurrent:", fw.current or "unknown")
            print("BootOrder:", ",".join(fw.order))
            for e in fw.entries:
                print(f"Boot{e.number}{'*' if e.active else ' '} {e.description}\n  {e.partition_guid or 'not GPT'}  {e.loader_path or 'not an EFI file'}")
            return 0
        if args.command == "configure":
            cfg = configure(fw, args.linux, args.windows)
            with args.output.open("x", encoding="utf-8") as fp:
                json.dump(cfg, fp, indent=2)
                fp.write("\n")
            print(f"Created {args.output}; inspect before installing or sharing")
            return 0
        cfg = validate_config(json.loads(args.config.read_text(encoding="utf-8-sig")))
        desired = plan(fw, cfg)
        print("BootCurrent:", fw.current or "unknown")
        print("Current order:", ",".join(fw.order))
        print("Desired order:", ",".join(desired))
        if fw.order == desired:
            print("Boot order already correct")
        elif not args.apply:
            print("Dry run: no firmware changes made")
        else:
            fresh = read_firmware()
            if fresh.order != fw.order or plan(fresh, cfg) != desired:
                raise RuntimeError("UEFI state changed during inspection; refusing to write")
            subprocess.run([EFI, "-o", ",".join(desired)], check=True)
            if read_firmware().order != desired:
                raise RuntimeError("Boot order verification failed; inspect firmware manually")
            print("Boot order successfully restored")
        return 0
    except (OSError, ValueError, KeyError, TypeError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
