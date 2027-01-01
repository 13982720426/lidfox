#!/usr/bin/env python3
import argparse
import bisect
import math
import datetime as dt
import json
import os
import re
import sys
import time
from collections import defaultdict


def parse_ts(s):
    return int(dt.datetime.strptime(s, "%Y-%m-%d %H:%M:%S").timestamp())


def parse_duration_sec(raw):
    if not raw or raw == "NA":
        return 0
    total = 0
    m = re.match(r"^(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?$", raw)
    if not m:
        return 0
    if m.group(1):
        total += int(m.group(1)) * 3600
    if m.group(2):
        total += int(m.group(2)) * 60
    if m.group(3):
        total += int(m.group(3))
    return total


def fmt_duration(sec):
    sec = max(0, int(sec))
    h = sec // 3600
    m = (sec % 3600) // 60
    s = sec % 60
    if h > 0:
        return f"{h}h{m:02d}m"
    if m > 0:
        return f"{m}m{s:02d}s"
    return f"{s}s"


def fmt_dt(ts):
    return dt.datetime.fromtimestamp(ts).strftime("%Y-%m-%d %H:%M:%S")


def read_lines_with_rotated(path):
    if not path:
        return
    candidates = [f"{path}.{i}" for i in range(20, 0, -1)] + [path]
    for p in candidates:
        if os.path.isfile(p) and os.access(p, os.R_OK):
            try:
                with open(p, "r", encoding="utf-8", errors="replace") as f:
                    yield from f
            except OSError:
                pass


def parse_kv(tokens):
    out = {}
    for tok in tokens:
        if "=" in tok:
            k, v = tok.split("=", 1)
            out[k] = v
    return out


def parse_battery_segments(path):
    segs = []
    for raw in read_lines_with_rotated(path):
        line = raw.strip()
        if len(line) < 20:
            continue
        m = re.match(r"^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\s+(.*)$", line)
        if not m:
            continue
        try:
            line_ts = parse_ts(m.group(1))
        except ValueError:
            continue
        kv = parse_kv(m.group(2).split())
        if not {"reason", "source", "duration"} <= kv.keys():
            continue
        dur = parse_duration_sec(kv.get("duration", "0s"))
        start_ts = int(kv["start_ts"]) if kv.get("start_ts", "").isdigit() else max(0, line_ts - dur)
        end_ts = int(kv["end_ts"]) if kv.get("end_ts", "").isdigit() else line_ts
        if not 0 <= start_ts <= end_ts < 253402214400:
            continue
        start_pct = int(kv["start"].rstrip("%")) if kv.get("start", "").rstrip("%").isdigit() else None
        end_pct = int(kv["end"].rstrip("%")) if kv.get("end", "").rstrip("%").isdigit() else None
        try:
            delta = int(kv.get("delta", ""))
        except ValueError:
            delta = None
        phase = kv.get("phase", "")
        reason = kv.get("reason", "")
        if not phase:
            # 旧日志的 wake_gap 是前一段结束的原因，未记录缺口本身。
            phase = "legacy"
        segs.append({
            "start_ts": start_ts,
            "end_ts": end_ts,
            "duration_sec": end_ts - start_ts,
            "end_source": kv.get("end_source", kv["source"]),
            "source": kv.get("source", "unknown"),
            "reason": reason,
            "phase": phase,
            "start_pct": start_pct,
            "end_pct": end_pct,
            "delta": delta,
        })
    segs.sort(key=lambda x: (x["start_ts"], x["end_ts"]))
    return segs


def group_sessions(segs):
    sessions = []
    cur = []
    for seg in segs:
        if not cur:
            cur = [seg]
        else:
            prev = cur[-1]
            gap = seg["start_ts"] - prev["end_ts"]
            if prev["reason"] in ("lid_open_or_unknown", "stopped") or gap > 120:
                sessions.append(cur)
                cur = [seg]
            else:
                cur.append(seg)
    if cur:
        sessions.append(cur)
    return sessions


def closed_intervals(segs):
    # 只计算有记录的合盖区间，避免跨会话统计开盖期间的事件。
    starts, ends = [], []
    for seg in segs:
        if ends and seg["start_ts"] <= ends[-1]:
            ends[-1] = max(ends[-1], seg["end_ts"])
        else:
            starts.append(seg["start_ts"])
            ends.append(seg["end_ts"])

    def contains(ts):
        i = bisect.bisect_right(starts, ts) - 1
        return i >= 0 and ts <= ends[i]
    return contains


def parse_load_samples(path, contains, redact=False):
    counts = defaultdict(int)
    max_cpu = defaultdict(float)
    max_rss = defaultdict(int)
    samples = 0
    for raw in read_lines_with_rotated(path):
        line = raw.strip()
        m = re.match(r"^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\s+(.*)$", line)
        if not m:
            continue
        try:
            ts = parse_ts(m.group(1))
        except ValueError:
            continue
        rest = m.group(2)
        ts_m = re.search(r"\bts=(\d+)\b", rest)
        if ts_m:
            ts = int(ts_m.group(1))
        if not contains(ts):
            continue
        top_m = re.search(r"\btop_cpu_ge20=(.*)$", rest)
        if not top_m:
            continue
        samples += 1
        seen = set()
        payload = top_m.group(1).strip()
        if not payload or payload == "none":
            continue
        for entry in payload.split("|"):
            entry = entry.strip()
            if not entry:
                continue
            kv = parse_kv(entry.split())
            name = kv.get("name", "unknown")
            cpu_s = kv.get("cpu", "0%").rstrip("%")
            rss_s = kv.get("rss_kib", "0")
            try:
                cpu = float(cpu_s)
            except ValueError:
                cpu = 0.0
            try:
                rss = int(rss_s)
            except ValueError:
                rss = 0
            if not math.isfinite(cpu) or cpu < 20:
                continue
            if name not in seen:
                counts[name] += 1
                seen.add(name)
            if cpu > max_cpu[name]:
                max_cpu[name] = cpu
            if rss > max_rss[name]:
                max_rss[name] = rss
    ranked = sorted(counts.keys(), key=lambda n: (counts[n], max_cpu[n]), reverse=True)[:5]
    top = []
    for idx, name in enumerate(ranked, 1):
        label = f"process_{idx}" if redact else name
        top.append({
            "name": label,
            "count": counts[name],
            "maxCpuPct": round(max_cpu[name], 1),
            "maxRssMiB": round(max_rss[name] / 1024.0, 1),
        })
    return samples, top


def parse_daemon_events(path, contains):
    events = {
        "corrections": 0,
        "sleepRequests": 0,
        "wakeGaps": 0,
        "thermalProtections": 0,
        "errors": 0,
    }
    for raw in read_lines_with_rotated(path):
        m = re.match(r"^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\s+\[([A-Z]+)\]\s+(.*)$", raw.strip())
        if not m:
            continue
        try:
            ts = parse_ts(m.group(1))
        except ValueError:
            continue
        if not contains(ts):
            continue
        lvl, msg = m.group(2), m.group(3)
        if lvl == "CORRECTION":
            events["corrections"] += 1
        elif lvl == "ERROR":
            events["errors"] += 1
        elif lvl == "PROTECT":
            if msg.startswith("sleep request ") and "accepted" not in msg and "failed" not in msg:
                events["sleepRequests"] += 1
            elif msg.startswith("thermal protection=1"):
                events["thermalProtections"] += 1
        elif lvl == "POWER" and msg.startswith("wake or sampling gap:"):
            events["wakeGaps"] += 1
    return events


def summarize(segs, battery_log, load_log, daemon_log, mode, days, redact):
    if not segs:
        return {
            "hasData": False,
            "mode": mode,
            "days": days,
        }
    start_ts = min(s["start_ts"] for s in segs)
    end_ts = max(s["end_ts"] for s in segs)
    total_sec = sum(s["duration_sec"] for s in segs)

    phases = {}
    for p in ("normal", "deep_save", "sleep_or_gap", "low_battery", "legacy", "other"):
        phases[p] = {"durationSec": 0, "batteryDelta": 0, "batteryDurationSec": 0, "ratePctPerHour": None}

    for s in segs:
        p = s["phase"] if s["phase"] in phases else "other"
        phases[p]["durationSec"] += s["duration_sec"]
        if s["source"] == s["end_source"] == "Battery" and s["delta"] is not None and s["delta"] <= 0:
            phases[p]["batteryDelta"] += s["delta"]
            phases[p]["batteryDurationSec"] += s["duration_sec"]

    for p, info in phases.items():
        if p != "sleep_or_gap" and info["batteryDurationSec"] >= 60:
            info["ratePctPerHour"] = round((-info["batteryDelta"] * 3600.0) / info["batteryDurationSec"], 2)

    start_pct, end_pct = segs[0]["start_pct"], segs[-1]["end_pct"]
    deltas = [s["delta"] for s in segs]
    total_delta = sum(deltas) if None not in deltas else None
    contains = closed_intervals(segs)
    load_samples, top_procs = parse_load_samples(load_log, contains, redact=redact)
    events = parse_daemon_events(daemon_log, contains)
    for proc in top_procs:
        proc["frequent"] = load_samples >= 10 and proc["count"] * 10 >= load_samples * 8

    return {
        "hasData": True,
        "mode": mode,
        "days": days,
        "startTime": fmt_dt(start_ts),
        "endTime": fmt_dt(end_ts),
        "durationSec": total_sec,
        "durationText": fmt_duration(total_sec),
        "startPct": start_pct,
        "endPct": end_pct,
        "deltaPct": total_delta,
        "phases": phases,
        "loadSamples": load_samples,
        "topProcesses": top_procs,
        "events": events,
    }


def render_text(rep, lang):
    zh = lang == "zh"
    if not rep["hasData"]:
        return "暂无合盖电池统计数据。" if zh else "No closed-lid battery data recorded yet."

    lines = []
    title = "LidFox · 合盖分析报告" if zh else "LidFox · Closed-Lid Report"
    lines.append(title)
    lines.append(f"{'时间范围' if zh else 'Window'}: {rep['startTime']} -> {rep['endTime']} ({rep['durationText']})")
    if rep["mode"] == "days" and rep["deltaPct"] is not None:
        lines.append(f"{'合盖累计净变化' if zh else 'Closed-lid net change'}: {rep['deltaPct']:+d}%")
    elif rep["mode"] == "last" and None not in (rep["startPct"], rep["endPct"], rep["deltaPct"]):
        lines.append(f"{'电量变化' if zh else 'Battery'}: {rep['startPct']}% -> {rep['endPct']}% ({rep['deltaPct']:+d}%)")

    lines.append("")
    lines.append("分阶段统计:" if zh else "Phases:")
    phase_names = {
        "normal": ("普通保活", "Normal keep-awake"),
        "deep_save": ("深度节能", "Deep Save"),
        "sleep_or_gap": ("休眠/唤醒间隔", "Sleep / gap"),
        "legacy": ("旧版未分阶段", "Legacy unclassified"),
        "other": ("其他策略", "Other policies"),
        "low_battery": ("低电量保护", "Low battery"),
    }
    for key in phase_names:
        info = rep["phases"][key]
        if info["durationSec"] == 0:
            continue
        label = phase_names[key][0] if zh else phase_names[key][1]
        rate_str = f" {info['ratePctPerHour']:.1f}%/h" if info["ratePctPerHour"] is not None else ""
        delta_str = f" ({info['batteryDelta']:+d}%)" if info["batteryDurationSec"] > 0 else ""
        lines.append(f"  - {label}: {fmt_duration(info['durationSec'])}{delta_str}{rate_str}")

    lines.append("")
    lines.append(("高负载进程 (CPU >= 20%):" if zh else "High-Load Processes (CPU >= 20%):"))
    lines.append(f"  {'采样次数' if zh else 'Samples'}: {rep['loadSamples']}")
    if rep["topProcesses"]:
        for p in rep["topProcesses"]:
            lines.append(f"  - {p['name']}: {p['count']}x (max {p['maxCpuPct']}%, {p['maxRssMiB']} MiB)")
            if p["frequent"]:
                lines.append("    高频出现，建议排查后台活动" if zh else "    Frequent high CPU samples; check background activity")
    else:
        lines.append("  - " + ("无记录" if zh else "none"))

    ev = rep["events"]
    lines.append("")
    lines.append("系统事件:" if zh else "Events:")
    if zh:
        lines.append(
            f"  - 纠正防休眠: {ev['corrections']} 次 | 休眠请求: {ev['sleepRequests']} 次 | "
            f"唤醒间隔: {ev['wakeGaps']} 次 | 过热保护: {ev['thermalProtections']} 次 | 错误: {ev['errors']} 次"
        )
    else:
        lines.append(
            f"  - Corrections: {ev['corrections']} | Sleep requests: {ev['sleepRequests']} | "
            f"Wake gaps: {ev['wakeGaps']} | Thermal: {ev['thermalProtections']} | Errors: {ev['errors']}"
        )
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(prog="lidfox report")
    scope = parser.add_mutually_exclusive_group()
    scope.add_argument("--last", action="store_true", help="Show the most recent closed-lid session (default)")
    scope.add_argument("--days", type=int, help="Aggregate sessions over the last N days")
    parser.add_argument("--json", action="store_true", help="Output JSON")
    parser.add_argument("--redact", action="store_true", help="Redact process names")
    parser.add_argument("--lang", choices=["en", "zh"], default="zh" if os.environ.get("LANG", "").startswith("zh") else "en")
    args = parser.parse_args()

    if args.days is not None and args.days < 1:
        parser.error("--days must be positive")

    batt_log = os.environ.get("LIDFOX_BATTERY_LOG", "/var/log/lidfox-battery.log")
    load_log = os.environ.get("LIDFOX_LOAD_LOG", "/var/log/lidfox-load.log")
    daemon_log = os.environ.get("LIDFOX_LOG", "/var/log/lidfox.log")

    segs = parse_battery_segments(batt_log)
    if args.days and args.days > 0:
        now = int(os.environ.get("LIDFOX_REPORT_NOW", str(int(time.time()))))
        cutoff = now - args.days * 86400
        chosen = [s for s in segs if cutoff <= s["end_ts"] <= now]
        rep = summarize(chosen, batt_log, load_log, daemon_log, mode="days", days=args.days, redact=args.redact)
    else:
        sessions = group_sessions(segs)
        chosen = sessions[-1] if sessions else []
        rep = summarize(chosen, batt_log, load_log, daemon_log, mode="last", days=None, redact=args.redact)

    if args.json:
        print(json.dumps(rep, ensure_ascii=False))
    else:
        print(render_text(rep, args.lang))


if __name__ == "__main__":
    main()
