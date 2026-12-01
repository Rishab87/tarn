#!/usr/bin/env python3
"""Tarn's model-picking rule, outside the Mac app.

The same rule as ModelFit in Tarn/Model/Catalog.swift, written against a plain description of a
computer (memory pools), so a port to Windows or Linux has something to copy and to check itself
against. docs/MODELS.md explains the rule.

    python3 scripts/model_fit.py            # what each example computer gets
    python3 scripts/model_fit.py --write    # also rewrite scripts/fit-vectors.json

TarnTests reads fit-vectors.json and requires the Swift rule to give the same answers.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GIB = 1 << 30
CONTEXT_STEPS = [32768, 16384, 8192]
MIN_TOKENS_PER_SEC = 12.0
BANDWIDTH_EFFICIENCY = 0.62
PROMPT_CACHE_BYTES = 256 * 1048576
BIGGER_CONTEXT = 8192
UNTESTED_HEADROOM = 0.95


def footprint(m: dict, context: int) -> int:
    return m["file"]["size"] + m["kvBytesPerToken"] * context + m["overheadBytes"] + PROMPT_CACHE_BYTES


def bytes_per_token(m: dict) -> float:
    return float(m["file"]["size"]) * (m["activeParamsB"] / m["totalParamsB"])


def placement(m: dict, context: int, pools: list[dict], extra_bytes: int = 0) -> list[float] | None:
    """Share of the weights in each pool, fastest first; None if the model doesn't fit.
    extra_bytes must also sit in the first pool (faster answers' buffers)."""
    extras = footprint(m, context) - m["file"]["size"] + extra_bytes
    if not pools or extras > pools[0]["budgetBytes"]:
        return None
    left = m["file"]["size"]
    shares = []
    for i, pool in enumerate(pools):
        room = max(0, pool["budgetBytes"] - (extras if i == 0 else 0))
        take = min(left, room)
        shares.append(take / m["file"]["size"])
        left -= take
    return shares if left == 0 else None


def tokens_per_sec(m: dict, shares: list[float], pools: list[dict]) -> float | None:
    used = [(s, p) for s, p in zip(shares, pools) if s > 0]
    if len(used) == 1:
        speed = used[0][1].get("bytesPerSec")
        return None if speed is None else speed / bytes_per_token(m)
    seconds = 0.0
    for share, pool in used:
        if pool.get("bytesPerSec") is None:
            return None
        seconds += share * bytes_per_token(m) / pool["bytesPerSec"]
    return 1 / seconds if seconds > 0 else None


def mtp_extra(m: dict, context: int) -> int | None:
    """Faster answers' (MTP) extra memory at this context: the measured step, or the next larger one."""
    steps = [(int(k), v) for k, v in ((m.get("mtp") or {}).get("extraBytes") or {}).items() if int(k) >= context]
    return min(steps)[1] if steps else None


def speed_up_fits(pick: dict | None, pools: list[dict]) -> bool:
    """MTP may go on only if its extra memory fits at the pick's own context step: context wins."""
    if not pick:
        return False
    m, ctx = pick["model"], pick["context"]
    extra = mtp_extra(m, ctx)
    if extra is None or placement(m, ctx, pools) is None:
        return False
    return placement(m, ctx, pools, extra) is not None


def fit(m: dict, pools: list[dict]) -> dict | None:
    for ctx in CONTEXT_STEPS:
        if ctx > m["maxContext"]:
            continue
        shares = placement(m, ctx, pools)
        if shares is not None:
            return {"model": m, "context": ctx, "footprint": footprint(m, ctx), "tps": tokens_per_sec(m, shares, pools)}
    return None


def bigger_pick(rec: dict, catalog: list[dict], profile: dict) -> dict | None:
    pools = profile["pools"]
    stronger = [m for m in catalog if m["quality"] > rec["model"]["quality"]]
    better = [m for m in stronger if not m.get("untested")]
    if not better:
        roomy = [dict(p, budgetBytes=int(p["budgetBytes"] * UNTESTED_HEADROOM)) for p in pools]
        fits = [f for f in (fit(m, roomy) for m in stronger) if f and (f["tps"] or 0) >= MIN_TOKENS_PER_SEC]
        return max(fits, key=lambda f: (f["model"]["quality"], -f["footprint"]), default=None)
    # A stretch pick goes past the comfortable budget: the last pool takes whatever doesn't fit.
    stretched = pools[:-1] + [dict(pools[-1], budgetBytes=1 << 60)]

    def stretch(m: dict) -> dict:
        shares = placement(m, BIGGER_CONTEXT, stretched)
        return {"model": m, "context": BIGGER_CONTEXT, "footprint": footprint(m, BIGGER_CONTEXT),
                "tps": None if shares is None else tokens_per_sec(m, shares, stretched)}

    picks = [stretch(m) for m in better]
    fitting = [p for p in picks if p["footprint"] <= 0.9 * profile["ramBytes"]]
    if fitting:
        fast = [p for p in fitting if (p["tps"] if p["tps"] is not None else float("inf")) >= MIN_TOKENS_PER_SEC]
        if fast:
            return max(fast, key=lambda p: p["model"]["quality"])
        return max(fitting, key=lambda p: p["tps"] or 0)
    return min(picks, key=lambda p: (p["model"]["activeParamsB"], p["footprint"]))


def picks(profile: dict, catalog: list[dict]) -> dict:
    pools = profile["pools"]
    budget = sum(p["budgetBytes"] for p in pools)
    fits = [f for f in (fit(m, pools) for m in catalog if not m.get("untested")) if f]
    fast = [f for f in fits if (f["tps"] if f["tps"] is not None else float("inf")) >= MIN_TOKENS_PER_SEC]
    pool = fast or sorted(fits, key=lambda f: f["footprint"])[:1]
    if not pool:
        return {"recommended": None, "lighter": None, "bigger": None, "budgetBytes": budget}
    order = lambda f: (-f["model"]["quality"], f["footprint"])
    rec = min(pool, key=order)
    others = [f for f in fits if f["model"]["id"] != rec["model"]["id"]]
    light = [f for f in others if f["footprint"] <= 0.6 * rec["footprint"]]
    lighter = min(light, key=order) if light else min((f for f in others if f["footprint"] < rec["footprint"]), key=lambda f: f["footprint"], default=None)
    return {"recommended": rec, "lighter": lighter, "bigger": bigger_pick(rec, catalog, profile), "budgetBytes": budget}


# --- Apple Silicon: how a Mac becomes a profile (HardwareProfile.appleSilicon in Swift) ---

def mac_budget(ram_bytes: int, gpu_working_set_bytes: int | None) -> int:
    ram = float(ram_bytes)
    reserve = min(max(0.5 * ram, 4.5 * GIB), 12 * GIB)
    gpu = float(gpu_working_set_bytes if gpu_working_set_bytes is not None else int(ram * (0.75 if ram > 36 * GIB else 2.0 / 3.0))) - 0.5 * GIB
    return int(max(0, min(ram - reserve, gpu)))


def mac_profile(ram_gb: int, working_set_share: float, bandwidth_gbs: float | None) -> dict:
    ram = ram_gb * GIB
    speed = None if bandwidth_gbs is None else bandwidth_gbs * 1e9 * BANDWIDTH_EFFICIENCY
    return {"ramBytes": ram, "pools": [{"kind": "unified", "budgetBytes": mac_budget(ram, int(float(ram) * working_set_share)), "bytesPerSec": speed}]}


# Macs: (name, RAM in GB, share of RAM macOS lets the GPU keep, memory bandwidth in GB/s).
MACS = [
    ("8 GB M1", 8, 0.67, 68), ("16 GB M1", 16, 0.74, 68), ("16 GB M5", 16, 0.74, 153), ("24 GB M4 Pro", 24, 0.74, 273),
    ("32 GB M3 Pro", 32, 0.78, 150), ("36 GB M5 Pro", 36, 0.78, 307), ("64 GB M5 Max", 64, 0.8, 614),
    ("96 GB M5 Max", 96, 0.8, 614), ("128 GB M5 Max", 128, 0.8, 614), ("256 GB M3 Ultra", 256, 0.8, 819),
    ("512 GB M3 Ultra", 512, 0.8, 819), ("16 GB, unknown chip", 16, 0.74, None),
]

# PCs: made-up numbers that exercise more than one pool. Real ones come from detection and a
# timed run on the machine (see "Other systems" in docs/MODELS.md).
PCS = [
    ("PC: 24 GB graphics card, 64 GB RAM", 64, [("gpu", 22, 400e9), ("system", 48, 30e9)]),
    ("PC: 8 GB graphics card, 16 GB RAM", 16, [("gpu", 7, 250e9), ("system", 8, 25e9)]),
    ("PC: no graphics card, 32 GB RAM", 32, [("system", 20, 30e9)]),
]


def vectors(catalog: list[dict]) -> list[dict]:
    cases = []
    for name, ram, share, bw in MACS:
        cases.append({"name": name, "mac": {"ramGB": ram, "workingSetShare": share, "bandwidthGBs": bw}, "profile": mac_profile(ram, share, bw)})
    for name, ram, pools in PCS:
        cases.append({"name": name, "profile": {"ramBytes": ram * GIB, "pools": [{"kind": k, "budgetBytes": int(g * GIB), "bytesPerSec": s} for k, g, s in pools]}})
    for c in cases:
        p = picks(c["profile"], catalog)
        ident = lambda f: None if f is None else f["model"]["id"]
        c["expect"] = {
            "budgetBytes": p["budgetBytes"],
            "recommended": ident(p["recommended"]), "recommendedContext": p["recommended"]["context"] if p["recommended"] else None,
            "recommendedFootprint": p["recommended"]["footprint"] if p["recommended"] else None,
            "lighter": ident(p["lighter"]), "bigger": ident(p["bigger"]), "biggerContext": p["bigger"]["context"] if p["bigger"] else None,
            "recommendedSpeedUp": speed_up_fits(p["recommended"], c["profile"]["pools"]),
            "lighterSpeedUp": speed_up_fits(p["lighter"], c["profile"]["pools"]),
        }
        c["_speeds"] = {k: (None if p[k] is None or p[k]["tps"] is None else round(p[k]["tps"], 1)) for k in ("recommended", "bigger")}
    return cases


def main() -> None:
    catalog = json.loads((ROOT / "Tarn" / "Resources" / "catalog.json").read_text())
    cases = vectors(catalog)
    print(f"{'computer':38} {'budget':>8}  {'recommended':26} {'lighter':12} most capable   (+ = faster answers fit)")
    for c in cases:
        e, s = c["expect"], c["_speeds"]
        rec = f"{e['recommended']}{'+' if e['recommendedSpeedUp'] else ''} @{(e['recommendedContext'] or 0) // 1024}K" + (f" {s['recommended']:.0f}/s" if s["recommended"] else "")
        big = "-" if not e["bigger"] else f"{e['bigger']} @{e['biggerContext'] // 1024}K" + (f" {s['bigger']:.0f}/s" if s["bigger"] else "")
        light = str(e["lighter"]) + ("+" if e["lighterSpeedUp"] else "")
        print(f"{c['name']:38} {e['budgetBytes'] / GIB:7.1f}G  {rec:26} {light:12} {big}")
    if "--write" in sys.argv:
        for c in cases:
            del c["_speeds"]
        out = ROOT / "scripts" / "fit-vectors.json"
        out.write_text(json.dumps(cases, indent=1) + "\n")
        print(f"Wrote {len(cases)} cases to {out.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
