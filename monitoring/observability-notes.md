# PromQL 与可观测性练习笔记

日期：2026-12-28  
环境：WSL2 Ubuntu 22.04 + vLLM 0.35.0 + Prometheus 3.17.0 + Grafana 12.4.2

## 1. 基础查询

| 查询 | 含义 | 空闲时结果 |
|---|---|---:|
| `vllm:num_requests_running` | 当前正在运行的请求数（Gauge） | 0 |
| `vllm:num_requests_waiting` | 当前等待调度的请求数（Gauge） | 0 |
| `vllm:num_requests_running{model_name="qwen2.5-7b"}` | 用标签筛选指定模型 | 0 |
| `sum(vllm:num_requests_running)` | 去掉其他标签，汇总所有序列 | 0 |
| `vllm:generation_tokens_total` | vLLM 启动以来累计生成的 token 数（Counter） | 不为 0，但持续不变 |

查询结果中的标签来自两处：

- `engine`、`model_name`：vLLM 暴露指标时自带
- `job`、`instance`、`environment`、`service`：在 `prometheus.yml` 采集配置中添加

## 2. Counter 与 rate

发送负载后，直接读取 `/metrics` 可以看到累计值：

- `vllm:prompt_tokens_total = 3733`
- `vllm:generation_tokens_total = 6432`
- `vllm:request_success_total{finished_reason="stop"} = 101`
- 其他 `finished_reason` 对应的值都是 0

用 PromQL 查询：

```promql
sum(rate(vllm:generation_tokens_total[1m]))
```

本次结果约为 **65.40 tokens/s**。

解释：

- `[1m]`：选择最近 1 分钟的采样点
- `rate(...)`：计算计数器平均每秒增长量
- `sum(...)`：汇总所有序列
- 这是最近 1 分钟的平均生成速度，不是峰值，也不是基准测试时的 658.93 tok/s
- 如果超过 1 分钟没有新请求，结果会回到 0；vLLM 重启后 Counter 会归零

## 3. Histogram 与 P95

用 PromQL 查询：

```promql
histogram_quantile(0.95, sum by (le) (rate(vllm:time_to_first_token_seconds_bucket[1m])))
```

本次结果约为 **2.105 秒**。

含义：在这段统计窗口内，约 95% 的请求从发出到收到第一个 token 的延迟不超过 2.105 秒。

解释：

- `_bucket` 是直方图的桶计数，标签 `le` 表示“小于等于该秒数”
- `rate(...[1m])`：计算每个桶的增长速率
- `sum by (le)`：保留 `le` 标签并汇总
- `histogram_quantile(0.95, ...)`：从直方图估算 95 分位数
- 这是根据桶边界估算的近似值
- 本次负载一次发出 20 条请求，但服务端 `max-num-seqs=8`，其余请求需要排队，所以 P95 TTFT 达到约 2.1 秒
- 之前的受控基准测试中，客户端并发限制为 8，平均 TTFT 为 372.10 ms；两者负载模式不同，不能直接比较

## 4. 排查经验

1. 查询结果为 0 时，先确认当前是否真的有负载。
2. vLLM 重启后 Counter 从 0 开始；Prometheus 页面要重新执行查询并确认 Evaluation time 为当前时间。
3. 查询 `rate(...[1m])` 要在一分钟内有新请求。
4. 先查 `/metrics` 原始值，再查 Prometheus，最后查 Grafana；逐层缩小范围。
5. 看数据前先确认指标类型：Gauge、Counter 还是 Histogram。

## 5. 下一步

- 写第一条“服务不可用”告警规则：`up{job="vllm"} == 0`
- 写第二条“请求排队”告警规则：`vllm:num_requests_waiting > 0`
- 理解告警状态和 `for` 持续时间，并用停止 vLLM 的方式触发告警
