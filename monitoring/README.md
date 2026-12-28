# vLLM 监控栈：Prometheus + Grafana

本目录用 Docker Compose 运行 Prometheus 和 Grafana，采集并展示 WSL Ubuntu 中本机 vLLM 的 `/metrics`。

## 架构

```text
vLLM（WSL Ubuntu 本机进程，监听 :8000）
        │  /metrics
        ▼
Prometheus（Docker 容器，:9090）
        │  PromQL
        ▼
Grafana（Docker 容器，:3000）
```

Prometheus 在容器里运行，容器内的 `localhost` 指向容器自身，因此采集目标写为：

```text
host.docker.internal:8000
```

Compose 中的 `extra_hosts` 将 `host.docker.internal` 映射到宿主机网关；Grafana 则通过 Compose 内部服务名 `http://prometheus:9090` 访问 Prometheus。

## 文件说明

- `docker-compose.yml`：定义 Prometheus、Grafana 容器、端口、数据卷和自动配置目录
- `prometheus/prometheus.yml`：每 2 秒抓取 Prometheus 自身和 vLLM 的指标
- `prometheus/alerts.yml`：Prometheus 告警规则
- `grafana/provisioning/datasources/prometheus.yml`：自动配置 Prometheus 数据源
- `grafana/provisioning/dashboards/dashboards.yml`：让 Grafana 从 JSON 文件自动加载仪表盘
- `grafana/provisioning/dashboards/vllm-overview.json`：vLLM Overview 仪表盘
- `observability-notes.md`：PromQL 与告警练习笔记

## 启动与访问

前置条件：

- Docker Desktop 正在运行，WSL 2 后端已启用，并且 Ubuntu 发行版启用了 WSL Integration
- vLLM 正在运行：`~/vllm-ops-lab/scripts/status-vllm.sh` 返回健康

```bash
cd ~/vllm-ops-lab/monitoring
docker compose up -d
docker compose ps
```

- Prometheus：http://localhost:9090
- Prometheus 采集目标：http://localhost:9090/targets
- Grafana：http://localhost:3000（本地实验初始账号：`admin / admin`）
- 仪表盘：**Dashboards → vLLM Ops → vLLM Overview**

正常情况下 Targets 页面中 `prometheus` 和 `vllm` 均为 `UP`。

![Prometheus Targets](../docs/images/prometheus-targets.png)

## 仪表盘面板与查询

`vllm-overview.json` 包含七个面板。Grafana 中的 `$__rate_interval` 会根据采集间隔和时间范围自动选择速率窗口；在 Prometheus UI 里手动查询时可以用 `[1m]`。

| 面板 | 含义 | 核心 PromQL |
|---|---|---|
| Running and Waiting Requests | 运行中与等待调度的请求数 | `vllm:num_requests_running`、`vllm:num_requests_waiting` |
| KV Cache Usage (Peak) | 所选时间范围 KV Cache 使用率峰值 | `max(vllm:kv_cache_usage_perc)` |
| Prefix Cache Hit Rate (Peak) | 所选时间范围前缀缓存命中率峰值 | `sum(rate(vllm:prefix_cache_hits_total[$__rate_interval])) / sum(rate(vllm:prefix_cache_queries_total[$__rate_interval]))` |
| Token Throughput | Prompt 与生成 token 速率 | `sum(rate(vllm:prompt_tokens_total[$__rate_interval]))`、`sum(rate(vllm:generation_tokens_total[$__rate_interval]))` |
| Finished Requests per Second | 按结束原因统计的完成请求速率 | `sum by (finished_reason) (rate(vllm:request_success_total[$__rate_interval]))` |
| TTFT | 首 token 延迟的 P50、P95、均值 | `histogram_quantile(0.95, sum by (le) (rate(vllm:time_to_first_token_seconds_bucket[$__rate_interval])))` |
| Inter-Token Latency | 相邻输出 token 间隔的 P95、均值 | `histogram_quantile(0.95, sum by (le) (rate(vllm:inter_token_latency_seconds_bucket[$__rate_interval])))` |

`vllm:kv_cache_usage_perc` 是 0～1 的比例，Grafana 使用 `percentunit` 显示为百分比。

## 负载观察记录

在一个持续负载实验中，每轮同时发送 20 条聊天请求，共进行 10 轮，每轮结束后等待 1 秒。该负载超过了服务端 `max-num-seqs=8` 的并行处理上限，因此可以观察到排队现象。

![Grafana 负载观察](../docs/images/grafana-overview.png)

观察到的现象：

- **Running / Waiting**：出现了运行和等待请求的尖峰，Waiting 高于 Running，说明服务器端发生了排队。
- **KV Cache**：所选时间范围内的峰值为 **1.1%**，说明这次短对话负载还没有造成 KV Cache 压力。启动指标显示共有 1088 个 block、每 block 64 tokens，总容量 69,632 tokens；1.1% 约等于 766 tokens，与短回复场景吻合。
- **Token Throughput**：生成吞吐峰值约 **650～700 tok/s**，与之前 `vllm bench serve` 在并发 8 下的 658.93 tok/s 基线处于同一量级。
- **Finished Requests per Second**：完成请求速率峰值约 **10 req/s**，结束原因曲线主要来自 `stop`，没有明显的 `error` 或 `abort` 增长。
- **TTFT**：负载期间上升到约 **2.0～2.5 秒**，明显高于基准测试中客户端限制并发 8 时的 372ms，说明排队会显著增加用户等待时间。
- **Inter-Token Latency**：上升至约 **20ms**，高于基准测试并发 8 的平均 TPOT 7.55ms。
- **Prefix Cache Hit Rate**：最初面板峰值显示 **0.0%**，经原始计数器验证后确认是测试 prompt 太短，见下一节。

### 排查记录：Prefix Cache 命中率为什么是 0%

1. 查看 `vllm:cache_config_info`，确认 `enable_prefix_caching="True"`、`block_size="64"`。也就是说自动前缀缓存已开启，并按 64 个 token 的 block 管理。
2. 先发送两条相同的短请求。`vllm:prefix_cache_queries_total` 从 8140 增加到 8256（+116 = 2 × 58 tokens），但 `hits_total` 始终为 0。原因是每条请求只有 58 个 prompt tokens，小于一个 block 的 64 tokens，没有可复用的完整 block。
3. 再把同一段文字重复五次，使每条 prompt 达到 174 tokens，并顺序发送两次。`queries_total` 从 8256 增加到 8604（+348 = 2 × 174），`hits_total` 从 0 增加到 128。
4. 128 = 2 × 64。第二条请求命中了前两个完整 block（128 tokens），最后 46 tokens 不足一个 block，不参与命中。前缀缓存工作正常。

结论：

- `prefix_cache_queries_total` 和 `prefix_cache_hits_total` 的单位是 **token 数**，不是请求数。
- 自动前缀缓存按完整 block 命中；短于 `block_size` 的 prompt 命中率为 0 是正常行为。
- `external_prefix_cache_*` 为 0，是因为当前没有配置跨实例的 KV Cache 共享。
- 第二次请求总耗时从 0.8165 秒变为 0.8065 秒；总时间差异很小，因为 128 个输出 token 的生成时间占主导。前缀缓存的收益应重点看 TTFT 或预填充时间。

### 为什么这里的数字与基准测试不同

- 基准测试用 `max-concurrency` 限制客户端同时在途的请求数为 8；本轮负载一次同时发出 20 条，多出的请求由 vLLM 在服务端排队。
- 基准测试固定输入 256、输出 128，并启用 `ignore-eos`；聊天请求会因模型输出 EOS 而提前结束。
- 面板的速率是 `rate()` 在时间窗口上的平均；时间范围越小、窗口越短，越能看清短时突发。

## 常用运维命令

```bash
cd ~/vllm-ops-lab/monitoring

docker compose ps
docker compose logs --tail=50
docker compose logs -f grafana
docker compose restart grafana
docker compose stop
docker compose down
```

- `stop`：停止容器，保留容器和数据卷
- `down`：删除容器与 Compose 网络，保留命名数据卷
- `down -v`：连同 Prometheus、Grafana 的数据卷一起删除，**会清空历史监控数据**

如果改了 Grafana provisioning 下的 YAML 数据源配置，需要 `docker compose restart grafana` 才会重新加载；仪表盘 JSON 通常会在 30 秒内自动刷新。

## 告警规则

`prometheus/alerts.yml` 定义了以下两条规则：

| 告警 | 条件 | for | 级别 | 含义 |
|---|---|---|---|---|
| `VLLMTargetDown` | `up{job="vllm"} == 0` | 30s | critical | Prometheus 连续 30 秒抓不到 vLLM 的 `/metrics` |
| `VLLMRequestsWaiting` | `vllm:num_requests_waiting > 0` | 15s | warning | vLLM 等待队列连续 15 秒有请求 |

告警状态：

```text
Inactive → Pending → Firing → Inactive
```

- `Pending`：条件已满足，但还没持续满 `for` 指定的时间
- `Firing`：条件持续满足并正式触发
- `/rules` 查看所有规则的状态，`/alerts` 查看正在活跃的告警
- 当前没有接入 Alertmanager，所以告警不会发送外部通知，只在 Prometheus 页面显示

校验、重载和查看：

```bash
docker compose exec prometheus promtool check rules /etc/prometheus/alerts.yml
docker compose restart prometheus
```

然后访问 http://localhost:9090/rules 。

实测时停止 vLLM，约 30 秒后 `VLLMTargetDown` 进入 Firing，重新启动 vLLM 后回到 Inactive。使用 20 路并行负载持续发送请求时，`VLLMRequestsWaiting` 在等待数约 12、持续 15 秒后进入 Firing，负载结束后回到 Inactive。

![等待请求告警 Firing](../docs/images/alert-waiting-firing.png)

![规则恢复 Inactive](../docs/images/alerts-inactive.png)

## 网络与安全说明

- 当前环境到 Docker Hub 直连超时，本机 Docker Desktop 配置了 `https://docker.m.daocloud.io` 作为 `registry-mirrors` 后成功拉取镜像。该配置位于 Docker Desktop 设置中，不属于仓库内容。
- 监控端口仅绑定 `127.0.0.1`，不要在公网暴露 Prometheus、Grafana 或当前没有 API Key 的 vLLM。
- `admin / admin` 只适合本地学习；生产环境需要强密码、TLS、反向代理与访问控制。
- 本目录的仪表盘为文件供应（file provisioning），JSON 是配置源。要在 UI 中修改并长期保留，需要同步更新 JSON 并提交到 Git。
