#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$PROJECT_DIR/configs/vllm.env"

if [[ ! -f "$PID_FILE" ]]; then
    echo "[信息] 没有 PID 文件，vLLM 可能已经停止。"
    exit 0
fi

PID="$(cat "$PID_FILE")"

if ! kill -0 "$PID" 2>/dev/null; then
    echo "[信息] PID=$PID 的进程已经不存在，清理旧 PID 文件。"
    rm -f "$PID_FILE"
    exit 0
fi

if ! tr '\0' ' ' < "/proc/$PID/cmdline" 2>/dev/null | grep -q 'vllm'; then
    echo "[警告] PID $PID 对应的不是 vLLM 进程，已放弃停止操作。"
    rm -f "$PID_FILE"
    exit 1
fi

echo "[信息] 正在停止 vLLM（PID=$PID），请稍候..."
kill -TERM "$PID"

for ((i = 1; i <= 30; i++)); do
    if ! kill -0 "$PID" 2>/dev/null; then
        rm -f "$PID_FILE"
        echo "[成功] vLLM 已停止。"
        exit 0
    fi
    sleep 1
done

echo "[警告] 30 秒内没有退出，发送 KILL 强制终止。"
kill -KILL "$PID" 2>/dev/null || true
rm -f "$PID_FILE"
echo "[成功] 已强制停止。"
