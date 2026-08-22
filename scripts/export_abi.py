#!/usr/bin/env python3
"""Export one ABI json per contract from a solc combined-json build."""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path


def build_abi(solc: str, source: Path) -> dict[str, list]:
    result = subprocess.run(
        [solc, "--combined-json", "abi", str(source)],
        check=True,
        capture_output=True,
        text=True,
    )
    combined = json.loads(result.stdout)
    abi_by_name: dict[str, list] = {}
    for key, payload in combined.get("contracts", {}).items():
        name = key.rsplit(":", 1)[-1]
        abi = payload.get("abi")
        if isinstance(abi, str):
            abi = json.loads(abi)
        abi_by_name[name] = abi or []
    return abi_by_name


def write_outputs(abi_by_name: dict[str, list], out_dir: Path) -> list[tuple[Path, int]]:
    out_dir.mkdir(parents=True, exist_ok=True)
    written: list[tuple[Path, int]] = []
    for name, abi in sorted(abi_by_name.items()):
        if not abi:
            continue
        path = out_dir / f"{name}.json"
        path.write_text(json.dumps(abi, indent=2) + "\n", encoding="utf-8")
        written.append((path, len(abi)))
    return written


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--solc", default="solc", help="solc binary to invoke")
    parser.add_argument("--source", default=Path("ManualPriceFeed.sol"), type=Path)
    parser.add_argument("--out", default=Path("abi"), type=Path)
    args = parser.parse_args(argv)
    abi_by_name = build_abi(args.solc, args.source)
    for path, count in write_outputs(abi_by_name, args.out):
        print(f"{path} {count} entries")
    return 0


if __name__ == "__main__":
    sys.exit(main())
