#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$PROJECT_DIR/configs/vllm.env"

PID=""
if [[ -f "$PID_FILE" ]]; then
    PID="$(cat "$PID_FILE")"
fi

if [[ -n "$PID" ]] && kill -0 "$PID" 2>/dev/null; then
    echo "进程状态：运行中（PID=$PID）"
else
    echo "进程状态：未运行"
fi

if curl -fsS --max-time 3 "http://127.0.0.1:${PORT}/health" >/dev/null 2>&1; then
    echo "健康检查：正常"
    echo "API 地址：http://127.0.0.1:${PORT}/v1"
    echo "模型名称：${SERVED_NAME}"
    exit 0
else
    echo "健康检查：失败（服务可能正在启动，或没有运行）"
    exit 1
fi
