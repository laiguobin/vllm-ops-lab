#!/usr/bin/env python3
"""Read vLLM benchmark JSON files and print a compact Markdown table."""

import json
from pathlib import Path


PROJECT_DIR = Path(__file__).resolve().parent.parent
RESULT_DIR = PROJECT_DIR / "benchmarks" / "results"


def fmt(value, digits=2):
    if value is None:
        return "-"
    return f"{float(value):.{digits}f}"


files = sorted(
    RESULT_DIR.glob("concurrency-*.json"),
    key=lambda path: int(path.stem.split("-")[1]),
)

if not files:
    raise SystemExit(f"没有找到压测结果：{RESULT_DIR}/concurrency-*.json")

print(
    "| 并发 | 成功/失败 | 耗时(s) | 输出吞吐(tok/s) | 总吞吐(tok/s) "
    "| 请求吞吐(req/s) | 平均TTFT(ms) | P99 TTFT(ms) | 平均TPOT(ms) | P99 TPOT(ms) |"
)
print("|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")

for path in files:
    data = json.loads(path.read_text(encoding="utf-8"))
    print(
        f"| {data.get('max_concurrency')} "
        f"| {data.get('completed', 0)}/{data.get('failed', 0)} "
        f"| {fmt(data.get('duration'))} "
        f"| {fmt(data.get('output_throughput'))} "
        f"| {fmt(data.get('total_token_throughput'))} "
        f"| {fmt(data.get('request_throughput'))} "
        f"| {fmt(data.get('mean_ttft_ms'))} "
        f"| {fmt(data.get('p99_ttft_ms'))} "
        f"| {fmt(data.get('mean_tpot_ms'))} "
        f"| {fmt(data.get('p99_tpot_ms'))} |"
    )

print()
print("数据文件：" + ", ".join(path.name for path in files))
