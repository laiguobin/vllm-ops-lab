#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$PROJECT_DIR/configs/vllm.env"

RESULT_DIR="$PROJECT_DIR/benchmarks/results"
CONCURRENCIES=(1 2 4 8)
NUM_PROMPTS=20
INPUT_LEN=256
OUTPUT_LEN=128
SEED=42

mkdir -p "$RESULT_DIR"

for C in "${CONCURRENCIES[@]}"; do
    echo
    echo "========== 并发数：$C =========="

    "$SCRIPT_DIR/stop-vllm.sh"
    "$SCRIPT_DIR/start-vllm.sh"

    "$VENV_DIR/bin/vllm" bench serve \
        --backend openai \
        --endpoint /v1/completions \
        --host 127.0.0.1 \
        --port "$PORT" \
        --model "$SERVED_NAME" \
        --tokenizer "$MODEL_DIR" \
        --dataset-name random \
        --random-input-len "$INPUT_LEN" \
        --random-output-len "$OUTPUT_LEN" \
        --num-prompts "$NUM_PROMPTS" \
        --max-concurrency "$C" \
        --ignore-eos \
        --temperature=0 \
        --seed "$SEED" \
        --save-result \
        --result-dir "$RESULT_DIR" \
        --result-filename "concurrency-${C}.json" \
        2>&1 | tee "$RESULT_DIR/concurrency-${C}.txt"
done

echo
echo "所有测试完成，结果保存在：$RESULT_DIR"
ls -lh "$RESULT_DIR"
