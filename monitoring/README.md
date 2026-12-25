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
- `grafana/provisioning/datasources/prometheus.yml`：自动配置 Prometheus 数据源
- `grafana/provisioning/dashboards/dashboards.yml`：让 Grafana 从 JSON 文件自动加载仪表盘
- `grafana/provisioning/dashboards/vllm-overview.json`：vLLM Overview 仪表盘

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
- **KV Cache**：所选时间范围内的峰值为 **1.1%**，说明这次短对话负载还没有造成 KV Cache 压力。
- **Token Throughput**：生成吞吐峰值约 **650～700 tok/s**，与之前 `vllm bench serve` 在并发 8 下的 658.93 tok/s 基线处于同一量级。
- **Finished Requests per Second**：完成请求速率峰值约 **10 req/s**，结束原因曲线主要来自 `stop`，没有明显的 `error` 或 `abort` 增长。
- **TTFT**：负载期间上升到约 **2.0～2.5 秒**，明显高于基准测试中客户端限制并发 8 时的 372ms，说明排队会显著增加用户等待时间。
- **Inter-Token Latency**：上升至约 **20ms**，高于基准测试并发 8 的平均 TPOT 7.55ms。
- **Prefix Cache Hit Rate**：即使重复发送相同 prompt，面板峰值仍显示 **0.0%**。这是一项待验证问题，需要用原始计数器确认是前缀缓存未命中、指标含义问题，还是采集/查询方式需要调整。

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

## 网络与安全说明

- 当前环境到 Docker Hub 直连超时，本机 Docker Desktop 配置了 `https://docker.m.daocloud.io` 作为 `registry-mirrors` 后成功拉取镜像。该配置位于 Docker Desktop 设置中，不属于仓库内容。
- 监控端口仅绑定 `127.0.0.1`，不要在公网暴露 Prometheus、Grafana 或当前没有 API Key 的 vLLM。
- `admin / admin` 只适合本地学习；生产环境需要强密码、TLS、反向代理与访问控制。
- 本目录的仪表盘为文件供应（file provisioning），JSON 是配置源。要在 UI 中修改并长期保留，需要同步更新 JSON 并提交到 Git。
