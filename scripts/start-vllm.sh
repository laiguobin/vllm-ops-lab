#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$PROJECT_DIR/configs/vllm.env"

mkdir -p "$LOG_DIR"

if [[ -f "$PID_FILE" ]] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
    echo "[提示] vLLM 已在运行，PID=$(cat "$PID_FILE")"
    exit 0
fi

[[ -x "$VENV_DIR/bin/vllm" ]] || { echo "[错误] 找不到 vLLM：$VENV_DIR/bin/vllm"; exit 1; }
[[ -f "$MODEL_DIR/config.json" ]] || { echo "[错误] 找不到模型：$MODEL_DIR"; exit 1; }
command -v curl >/dev/null 2>&1 || { echo "[错误] 找不到 curl"; exit 1; }
command -v ss >/dev/null 2>&1 || { echo "[错误] 找不到 ss"; exit 1; }

if ss -ltnH | awk '{print $4}' | grep -Eq "[:.]${PORT}$"; then
    echo "[错误] 端口 ${PORT} 已被占用，无法启动。"
    exit 1
fi

echo "===== $(date '+%F %T %Z') 启动 vLLM =====" >> "$LOG_FILE"

nohup "$VENV_DIR/bin/vllm" serve "$MODEL_DIR" \
    --served-model-name "$SERVED_NAME" \
    --host "$HOST" \
    --port "$PORT" \
    --max-model-len "$MAX_MODEL_LEN" \
    --gpu-memory-utilization "$GPU_MEMORY_UTILIZATION" \
    --max-num-seqs "$MAX_NUM_SEQS" \
    >> "$LOG_FILE" 2>&1 < /dev/null &

PID=$!
echo "$PID" > "$PID_FILE"
echo "[信息] 已启动后台进程 PID=$PID，正在等待服务就绪..."

for ((i = 1; i <= START_TIMEOUT; i += 2)); do
    if ! kill -0 "$PID" 2>/dev/null; then
        echo "[错误] vLLM 提前退出。日志末尾："
        tail -n 30 "$LOG_FILE"
        rm -f "$PID_FILE"
        exit 1
    fi

    if curl -fsS --max-time 2 "http://127.0.0.1:${PORT}/health" >/dev/null 2>&1; then
        echo "[成功] vLLM 已就绪：http://127.0.0.1:${PORT}/v1"
        echo "        模型名：$SERVED_NAME"
        echo "        日志：$LOG_FILE"
        exit 0
    fi

    sleep 2
done

echo "[错误] 等待超过 ${START_TIMEOUT} 秒，服务仍未就绪。"
echo "请查看日志：tail -n 50 $LOG_FILE"
exit 1
