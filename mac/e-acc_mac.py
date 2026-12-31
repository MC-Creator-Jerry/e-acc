#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""e-acc macOS edition - read-only link diagnostics and local link scoring.

Compliance boundary:
  * Only targets explicitly marked owned/public in config/network.json are probed.
  * Read-only ICMP / TCP / DNS / traceroute checks; no traffic forwarding, no proxy,
    no VPN, no hosts/DNS/route modification, no bypass of any access restriction.
  * Platform warning: developer only tests on Win64; this macOS build is UNTESTED.
"""
import argparse
import datetime
import json
import os
import re
import socket
import subprocess
import sys
import time
import webbrowser

VERSION = "1.9.1"
PHANTALCON_URL = "https://phantalcon.pages.dev/"
PLATFORM_WARNING = (
    "平台警告：开发者仅使用 Win64 平台验证，macOS 版本未经实测，"
    "遇兼容问题请到 GitHub 反馈。"
)
COMPLIANCE_NOTE = "只读诊断 · 不代理流量 · 不绕过访问限制"

ROOT = os.path.dirname(os.path.abspath(getattr(sys, "_MEIPASS", os.path.dirname(__file__))))
LOG_DIR = os.path.join(ROOT, "logs")


def app_dir():
    """Writable directory for logs (inside .app bundle is read-only on macOS)."""
    if sys.platform == "darwin":
        p = os.path.join(os.path.expanduser("~"), "Library", "Application Support", "e-acc")
    else:
        p = os.path.join(os.environ.get("LOCALAPPDATA", os.path.expanduser("~")), "e-acc")
    os.makedirs(p, exist_ok=True)
    return p


def load_config():
    candidates = [
        os.path.join(ROOT, "config", "network.json"),
        os.path.join(os.path.dirname(os.path.abspath(__file__)), "config", "network.json"),
    ]
    for p in candidates:
        if os.path.isfile(p):
            try:
                with open(p, "r", encoding="utf-8-sig") as f:
                    return json.load(f)
            except Exception:
                pass
    return {"targets": [], "dnsServers": []}


def diag_targets():
    cfg = load_config()
    return [t for t in cfg.get("targets", []) if t.get("owned") or t.get("public")]


def assert_diag(host):
    for t in diag_targets():
        if t.get("host") == host:
            return t
    raise ValueError("目标 %s 不在可诊断清单（owned 自有 或 public 公开只读）中。" % host)


def ping_probe(host, timeout_ms=1500):
    """Read-only ICMP probe via system ping; returns (ok, ms)."""
    if sys.platform == "win32":
        cmd = ["ping", "-n", "1", "-w", str(timeout_ms), host]
    else:
        cmd = ["ping", "-n", "-c", "1", "-W", str(max(1, timeout_ms // 1000)), host]
    try:
        p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           timeout=max(2, timeout_ms / 1000 + 1), text=True,
                           errors="replace", creationflags=0x08000000 if sys.platform == "win32" else 0)
        out = p.stdout + p.stderr
        m = re.search(r"(?:time|时间)[=<]\s*([\d.]+)\s*ms", out)
        if p.returncode == 0 and m:
            return True, float(m.group(1))
        # Some macOS locales print "0.123 ms" without "time=" prefix in certain builds
        m2 = re.search(r"([\d.]+)\s*ms", out)
        if p.returncode == 0 and m2:
            return True, float(m2.group(1))
    except Exception:
        pass
    return False, -1.0


def tcp_probe(host, port=443, timeout_ms=1500):
    t0 = time.monotonic()
    try:
        with socket.create_connection((host, int(port)), timeout=timeout_ms / 1000.0):
            return True, round((time.monotonic() - t0) * 1000, 1)
    except Exception:
        return False, -1.0


def dns_probe(host):
    t0 = time.monotonic()
    try:
        infos = socket.getaddrinfo(host, None)
        ips = sorted({i[4][0] for i in infos})
        return True, round((time.monotonic() - t0) * 1000, 1), ips
    except Exception as e:
        return False, -1.0, [str(e)]


def score_latency(ms):
    if ms < 0:
        return 0
    if ms <= 20:
        return 100
    if ms <= 100:
        return round(100 - ((ms - 20) / 80) * 40)
    if ms <= 200:
        return round(60 - ((ms - 100) / 100) * 30)
    if ms <= 400:
        return round(30 - ((ms - 200) / 200) * 30)
    return 0


def score_jitter(ms):
    if ms < 0:
        return 0
    return max(0, min(100, round(100 - ms)))


def score_loss(pct):
    return max(0, min(100, round(100 - (pct / 20) * 100)))


def score_from_samples(target, samples, total, interval_ms=150):
    if not samples:
        return {"Target": target, "Score": 0, "Grade": "D", "AvgMs": -1,
                "JitterMs": -1, "LossPct": 100, "Samples": total,
                "IntervalMs": interval_ms, "Advice": "全部丢包，主机不可达；仅诊断，不做转发"}
    avg = round(sum(samples) / len(samples), 1)
    jitter = 0.0
    if len(samples) > 1:
        jitter = round(sum(abs(samples[i] - samples[i - 1]) for i in range(1, len(samples))) / (len(samples) - 1), 1)
    loss = round((max(0, total - len(samples)) / total) * 100, 1)
    score = round(score_latency(avg) * 0.5 + score_jitter(jitter) * 0.2 + score_loss(loss) * 0.3)
    grade = "A" if score >= 85 else "B" if score >= 70 else "C" if score >= 50 else "D"
    advice = {
        "A": "链路优秀，无需调整",
        "B": "链路良好，可保持",
        "C": "延迟/抖动偏高，建议换用更近节点或错峰（只读建议，不改设置）",
        "D": "链路较差，建议排查本地网络或联系授权方（不做代理绕行）",
    }[grade]
    return {"Target": target, "Score": score, "Grade": grade, "AvgMs": avg,
            "JitterMs": jitter, "LossPct": loss, "Samples": total,
            "IntervalMs": interval_ms, "Advice": advice}


def format_score(s):
    return ("[{Grade}] {Target}  评分 {Score}/100  延迟 {AvgMs} ms · 抖动 {JitterMs} ms · 丢包 {LossPct}%\n"
            "     口径：本地 ICMP 只读 · 采样 {Samples} 次 · 间隔 {IntervalMs}ms（样本量影响可信度）\n"
            "     建议：{Advice}").format(**s)


def cmd_diag(count=3):
    targets = diag_targets()
    if not targets:
        return "无诊断目标。"
    lines = ["=== e-acc macOS 全站链路诊断（只读，不碰对方服务器） ==="]
    rows = []
    for t in targets:
        host = t["host"]
        samples = []
        for _ in range(count):
            ok, ms = ping_probe(host)
            if ok:
                samples.append(ms)
        if samples:
            rows.append((sum(samples) / len(samples), t, "平均 %.1f ms (%d/%d 通) [ICMP]" % (sum(samples) / len(samples), len(samples), count)))
        else:
            ok, ms = tcp_probe(host, t.get("port", 443))
            rows.append((ms if ok else 1e9, t, "%.1f ms [TCP:%s 连通]" % (ms, t.get("port", 443)) if ok else "无响应 [TCP:%s]" % t.get("port", 443)))
    rows.sort(key=lambda x: x[0])
    for _, t, desc in rows:
        lines.append("%-18s %-38s %s" % (t.get("name", ""), t["host"], desc))
    return "\n".join(lines)


def cmd_score(target, count=10, interval_ms=150):
    t = assert_diag(target)
    samples = []
    for i in range(count):
        ok, ms = ping_probe(t["host"])
        if ok:
            samples.append(ms)
        if i < count - 1:
            time.sleep(interval_ms / 1000.0)
    return format_score(score_from_samples(t["host"], samples, count, interval_ms))


def cmd_recommend(count=6, samples=6, group=""):
    targets = [t for t in diag_targets() if not group or t.get("group") == group][:count]
    if not targets:
        return "无可推荐目标。"
    lines = ["=== 智能选点报告（只读采样 %d 次/目标，按综合评分排序，不转发任何流量） ===" % samples]
    rows = []
    for t in targets:
        vals = []
        for i in range(samples):
            ok, ms = ping_probe(t["host"])
            if ok:
                vals.append(ms)
            if i < samples - 1:
                time.sleep(0.06)
        rows.append(score_from_samples(t["host"], vals, samples, 60))
    rows.sort(key=lambda r: r["Score"], reverse=True)
    for idx, r in enumerate(rows, 1):
        lines.append("%d. [%s] %s  评分 %d/100  延迟 %sms · 抖动 %sms · 丢包 %s%%" %
                     (idx, r["Grade"], r["Target"], r["Score"], r["AvgMs"], r["JitterMs"], r["LossPct"]))
    best = rows[0]
    lines.append("\n推荐：%s（评分 %d，等级 %s）—— %s" % (best["Target"], best["Score"], best["Grade"], best["Advice"]))
    lines.append("说明：本报告仅对已授权/公开目标做只读探测，推荐结果用于诊断参考，不进行任何流量转发或代理。")
    return "\n".join(lines)


def cmd_checkup():
    lines = ["=== e-acc macOS 一键体检（只读） ===", "平台：%s / %s" % (sys.platform, os.uname().machine if hasattr(os, "uname") else "unknown"),
             PLATFORM_WARNING, COMPLIANCE_NOTE, ""]
    cfg = load_config()
    servers = cfg.get("dnsServers", [])
    if servers:
        ok, ms, ips = dns_probe(servers[0])
        lines.append("DNS 候选 %s：%s（%s ms）" % (servers[0], "解析正常" if ok else "失败", ms))
    targets = diag_targets()
    if targets:
        ok, ms = ping_probe(targets[0]["host"])
        lines.append("链路样本 %s：%s" % (targets[0]["host"], "%.1f ms" % ms if ok else "无响应/ICMP受限"))
    return "\n".join(lines)


def cmd_hops(target, max_hops=20):
    assert_diag(target)
    try:
        p = subprocess.run(["traceroute", "-n", "-m", str(max_hops), "-w", "1", target],
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=60,
                           text=True, errors="replace")
        return "=== 逐跳路由 %s（只读） ===\n%s" % (target, (p.stdout or p.stderr).strip())
    except FileNotFoundError:
        return "=== 逐跳路由 %s ===\ntraceroute 不可用（macOS 需安装 Xcode 命令行工具），可改用只读诊断。" % target
    except Exception as e:
        return "=== 逐跳路由 %s ===\n执行失败：%s" % (target, e)


def cmd_monitor(target, count=10, interval_ms=2000):
    assert_diag(target)
    log = os.path.join(app_dir(), "timeline.jsonl")
    lines = ["=== 持续监测 %s（%d 次 · 只读留证） ===" % (target, count)]
    for i in range(count):
        ok, ms = ping_probe(target)
        rec = {"at": datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
               "target": target, "ms": ms if ok else -1, "lossPct": 0 if ok else 100}
        try:
            with open(log, "a", encoding="utf-8") as f:
                f.write(json.dumps(rec, ensure_ascii=False) + "\n")
        except Exception:
            pass
        lines.append("[%s] %s  %s" % (rec["at"], target, ("%.1f ms" % ms) if ok else "无响应"))
        if i < count - 1:
            time.sleep(interval_ms / 1000.0)
    return "\n".join(lines)


def cmd_bundle():
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    path = os.path.join(app_dir(), "e-acc-mac-bundle-%s.txt" % stamp)
    lines = ["=== e-acc macOS 脱敏诊断包（仅本地生成，不上传） ===",
             "生成时间：%s    版本：v%s" % (datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"), VERSION),
             "平台：%s    架构：%s" % (sys.platform, os.uname().machine if hasattr(os, "uname") else "unknown"),
             PLATFORM_WARNING, COMPLIANCE_NOTE, "",
             "----- 诊断目标清单（仅名称与域名） -----"]
    for t in diag_targets():
        lines.append("  %s | %s | %s" % (t.get("name", ""), t["host"], t.get("group", "")))
    lines += ["", "----- 一键体检 -----", cmd_checkup()]
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    return "诊断包已生成（脱敏）：%s" % path


def run_cli(args):
    cmd = (args.command or "").lower()
    if cmd == "diag":
        return cmd_diag(args.count)
    if cmd == "score":
        return cmd_score(args.target or "ak.hypergryph.com", args.count)
    if cmd == "recommend":
        return cmd_recommend(args.count, args.samples, args.group)
    if cmd == "checkup":
        return cmd_checkup()
    if cmd == "hops":
        return cmd_hops(args.target or "ak.hypergryph.com")
    if cmd == "monitor":
        return cmd_monitor(args.target or "ak.hypergryph.com", args.count)
    if cmd == "bundle":
        return cmd_bundle()
    return ("未知命令: %s。可用: diag/score/recommend/checkup/hops/monitor/bundle" % cmd)


def run_gui():
    import tkinter as tk
    from tkinter import ttk, scrolledtext

    root = tk.Tk()
    root.title("e-acc - 授权网络工具箱 (macOS 未测试版)")
    root.geometry("920x640")
    root.minsize(760, 520)

    # 平台警告条（醒目常驻）
    warn = tk.Label(root, text="⚠ " + PLATFORM_WARNING, bg="#fef3c7", fg="#92400e",
                    font=("PingFang SC", 10, "bold"), anchor="w", padx=12, pady=6)
    warn.pack(fill="x")

    head = tk.Frame(root, bg="#1f2937", padx=16, pady=10)
    head.pack(fill="x")
    tk.Label(head, text="e-acc", bg="#1f2937", fg="white", font=("PingFang SC", 16, "bold")).pack(side="left")
    tk.Label(head, text="  v%s · %s" % (VERSION, COMPLIANCE_NOTE), bg="#1f2937",
             fg="#9ca3af", font=("PingFang SC", 9)).pack(side="left")
    brand = tk.Label(head, text="PHANTALCON 幻鹰重构 ↗", bg="#1f2937", fg="#60a5fa",
                     font=("PingFang SC", 9, "underline"), cursor="hand2")
    brand.pack(side="right")
    brand.bind("<Button-1>", lambda e: webbrowser.open(PHANTALCON_URL))

    nb = ttk.Notebook(root)
    nb.pack(fill="both", expand=True, padx=12, pady=10)

    targets = diag_targets()
    host_var = tk.StringVar(value=targets[0]["host"] if targets else "")

    def make_tab(title, buttons):
        page = ttk.Frame(nb)
        nb.add(page, text=title)
        bar = ttk.Frame(page)
        bar.pack(fill="x", padx=8, pady=8)
        if title in ("链路诊断", "评分与选点"):
            ttk.Combobox(bar, textvariable=host_var,
                         values=[t["host"] for t in targets], width=38, state="readonly").pack(side="left", padx=(0, 8))
        out = scrolledtext.ScrolledText(page, wrap="none", font=("Menlo", 10))
        out.pack(fill="both", expand=True, padx=8, pady=(0, 8))

        def emit(text):
            out.insert("end", text + "\n")
            out.see("end")

        def run_async(fn, label):
            emit("正在执行 %s（只读，请稍候）..." % label)
            def worker():
                try:
                    result = fn()
                except Exception as e:
                    result = "[错误] %s" % e
                root.after(0, lambda: emit(result))
            import threading
            threading.Thread(target=worker, daemon=True).start()

        for text, fn, label in buttons:
            ttk.Button(bar, text=text, command=lambda fn=fn, label=label: run_async(fn, label)).pack(side="left", padx=4)
        return page

    make_tab("链路诊断", [
        ("全站诊断", lambda: cmd_diag(3), "全站诊断"),
        ("链路评分", lambda: cmd_score(host_var.get()), "链路评分"),
        ("逐跳路由", lambda: cmd_hops(host_var.get()), "逐跳路由"),
        ("一键体检", cmd_checkup, "一键体检"),
    ])
    make_tab("评分与选点", [
        ("链路评分", lambda: cmd_score(host_var.get()), "链路评分"),
        ("智能选点", lambda: cmd_recommend(6, 6), "智能选点"),
        ("持续监测", lambda: cmd_monitor(host_var.get(), 10, 2000), "持续监测"),
    ])
    make_tab("证据与诊断包", [
        ("脱敏诊断包", cmd_bundle, "生成诊断包"),
    ])
    root.mainloop()


def main():
    parser = argparse.ArgumentParser(description="e-acc macOS edition (read-only diagnostics)")
    parser.add_argument("--command", "-c", default="",
                        help="checkup/diag/score/recommend/hops/monitor/bundle (omit to open GUI)")
    parser.add_argument("--target", "-t", default="")
    parser.add_argument("--group", "-g", default="")
    parser.add_argument("--count", "-n", type=int, default=3)
    parser.add_argument("--samples", type=int, default=6)
    args = parser.parse_args()
    if args.command:
        print(run_cli(args))
    else:
        run_gui()


if __name__ == "__main__":
    main()
