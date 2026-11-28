#!/usr/bin/env python3
"""Find Shelly devices on the local network and maintain tools/shellys.csv.

Scans a subnet for the unauthenticated /shelly endpoint (answered by Gen1 and
Gen2+ devices). The CSV is keyed by MAC address, so re-running the tool
refreshes ip/model/firmware and appends new devices, while the manually
edited `room` and `name` columns are never overwritten. Devices that were not
seen this run are kept (with their old last_seen).

The CSV holds real IPs, so it is git-ignored. Stdlib only.

    tools/discover_shellys.py                    # scan own /24
    tools/discover_shellys.py --subnet 192.0.2.0/24
"""
import argparse
import csv
import ipaddress
import json
import socket
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from pathlib import Path

DEFAULT_CSV = Path(__file__).with_name("shellys.csv")
FIELDS = ["mac", "ip", "device_id", "model", "gen", "firmware", "auth",
          "shelly_name", "last_seen", "room", "name"]
MANUAL = ("room", "name")


def local_subnet() -> ipaddress.IPv4Network:
    # UDP connect sends nothing; it only makes the OS pick the outgoing interface.
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.connect(("192.0.2.1", 9))
        ip = s.getsockname()[0]
    return ipaddress.ip_network(f"{ip}/24", strict=False)


def get_json(ip: str, path: str, timeout: float):
    with urllib.request.urlopen(f"http://{ip}{path}", timeout=timeout) as r:
        return json.load(r)


def probe(ip: str, timeout: float):
    try:
        info = get_json(ip, "/shelly", timeout)
    except Exception:
        return None
    if not isinstance(info, dict) or "mac" not in info:
        return None
    gen = info.get("gen", 1)
    auth = info.get("auth_en", info.get("auth", False))
    row = {
        "mac": info["mac"].upper(),
        "ip": ip,
        "device_id": info.get("id", ""),
        "model": info.get("model") or info.get("type", ""),
        "gen": gen,
        "firmware": info.get("ver") or info.get("fw", ""),
        "auth": str(bool(auth)).lower(),
        "shelly_name": info.get("name") or "",
    }
    if gen == 1 and not auth:
        try:
            row["shelly_name"] = get_json(ip, "/settings", timeout).get("name") or ""
        except Exception:
            pass
    return row


def scan(net: ipaddress.IPv4Network, timeout: float, workers: int):
    ips = [str(h) for h in net.hosts()]
    with ThreadPoolExecutor(workers) as pool:
        return [r for r in pool.map(lambda i: probe(i, timeout), ips) if r]


def load(path: Path) -> dict:
    if not path.exists():
        return {}
    with path.open(newline="", encoding="utf-8") as f:
        return {r["mac"]: r for r in csv.DictReader(f)}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--subnet", help="CIDR to scan (default: own /24)")
    ap.add_argument("--csv", type=Path, default=DEFAULT_CSV)
    ap.add_argument("--timeout", type=float, default=1.0)
    ap.add_argument("--workers", type=int, default=64)
    args = ap.parse_args()

    net = ipaddress.ip_network(args.subnet, strict=False) if args.subnet else local_subnet()
    print(f"Scanning {net} ...")
    found = scan(net, args.timeout, args.workers)

    rows = load(args.csv)
    now = datetime.now().isoformat(timespec="seconds")
    new = 0
    for dev in found:
        old = rows.get(dev["mac"])
        new += old is None
        row = {k: "" for k in FIELDS}
        row.update({k: old.get(k, "") for k in MANUAL} if old else {})
        row.update(dev, last_seen=now)
        rows[dev["mac"]] = row

    with args.csv.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, FIELDS, extrasaction="ignore")
        w.writeheader()
        w.writerows(sorted(rows.values(), key=lambda r: (r.get("room", ""), r["mac"])))

    print(f"Found {len(found)} Shelly device(s), {new} new; {len(rows)} total in {args.csv}")
    print("Fill in the `room` and `name` columns by hand; re-runs keep them.")


if __name__ == "__main__":
    main()
