# vLLM Ops Lab

在 WSL2 + RTX 3080 12GB 上部署和维护 `Qwen2.5-7B-Instruct-AWQ` 的本地推理服务运维实践项目。

项目目标不是“把命令跑通一次”，而是让服务**可配置、可重复启动、可检查、可停止、有性能基线、有故障记录、可实时观测**。

## 架构

```text
客户端（curl / OpenAI 兼容客户端）
              │
              ▼
http://127.0.0.1:8000/v1  ── OpenAI 兼容 API
              │
              ▼
vLLM 0.35.0（Python 3.12 虚拟环境）
              │
              ▼
Qwen2.5-7B-Instruct-AWQ（4-bit 量化）
              │
              ▼
NVIDIA GeForce RTX 3080 12GB（WSL2 GPU 直通）
```

监控数据流：

```text
vLLM /metrics :8000 → Prometheus :9090 → Grafana :3000
```

运行环境：Windows 11 + WSL2 Ubuntu 22.04，NVIDIA 驱动 621.47，PyTorch 2.14.0+cu132。

## 已实现的能力

- 配置与脚本分离：模型、端口、并发和显存参数统一放在 [`configs/vllm.env`](configs/vllm.env)
- 后台启动：`start-vllm.sh` 用 `nohup` 启动服务、写入 PID 文件并轮询 `/health`
- 状态检查：同时检查进程是否存在以及 `/health` 是否正常
- 优雅停止：先发送 `SIGTERM`，30 秒未退出才用 `SIGKILL`
- 防止重复启动和端口冲突
- 日志保存到 `logs/vllm.log`
- 可复现压测：并发 1、2、4、8 的 JSON、终端输出和汇总报告
- 一次真实故障复盘：首次启动时缺少 C 编译器的排查记录
- 一次可观测性排查：从 Grafana 中 Prefix Cache 命中率 0% 出发，通过原始指标定位到 `block_size=64` 与短 prompt 的关系，并用长 prompt 验证命中
- Prometheus + Grafana 监控栈：自动发现并抓取 vLLM `/metrics`，预置 7 个面板的 Grafana 仪表盘
- 两条 Prometheus 告警规则：目标不可用（`VLLMTargetDown`）与请求排队（`VLLMRequestsWaiting`），并完成触发/恢复实测
- 通过 Docker Compose 启停监控组件；vLLM 仍保持 WSL 本机部署，不依赖容器运行

## 目录结构

```text
vllm-ops-lab/
├── README.md
├── .gitignore
├── requirements.lock
├── configs/
│   └── vllm.env
├── scripts/
│   ├── start-vllm.sh
│   ├── status-vllm.sh
│   ├── stop-vllm.sh
│   ├── run-benchmark.sh
│   └── summarize-benchmarks.py
├── monitoring/
│   ├── docker-compose.yml
│   ├── observability-notes.md
│   ├── prometheus/
│   │   ├── prometheus.yml
│   │   └── alerts.yml
│   └── grafana/
│       └── provisioning/
│           ├── datasources/prometheus.yml
│           └── dashboards/
│               ├── dashboards.yml
│               └── vllm-overview.json
├── benchmarks/
│   ├── baseline.md
│   └── results/
│       ├── concurrency-{1,2,4,8}.json
│       └── concurrency-{1,2,4,8}.txt
└── docs/
    ├── ai-infra-glossary.md
    ├── environment.md
    ├── incident-001-missing-c-compiler.md
    └── images/
        ├── alert-waiting-firing.png
        ├── alert-waiting-pending.png
        ├── alerts-inactive.png
        ├── grafana-overview.png
        └── prometheus-targets.png
```

`logs/`、模型权重和 Python 虚拟环境不会进入 Git。

## 快速使用

前置条件（当前环境已经满足）：

- WSL2 Ubuntu 22.04，且 `nvidia-smi` 可以看到 RTX 3080
- `~/vllm/.venv` 中已安装 vLLM 0.35.0
- 模型位于 `~/models/Qwen2.5-7B-Instruct-AWQ`
- 已安装 C/C++ 编译工具：`sudo apt install -y build-essential`

如果目录与这里不同，修改 [`configs/vllm.env`](configs/vllm.env) 中的路径即可。

### 启动、检查、停止

```bash
~/vllm-ops-lab/scripts/start-vllm.sh
~/vllm-ops-lab/scripts/status-vllm.sh
~/vllm-ops-lab/scripts/stop-vllm.sh
```

- 启动脚本会等待 `/health` 成功后才返回
- 正常情况下状态脚本返回退出码 `0`；不健康时返回 `1`
- 运行日志在 `~/vllm-ops-lab/logs/vllm.log`
- 服务只在 WSL 实例运行期间有效；WSL 完全关闭或 Windows 重启后需要重新运行启动脚本

### 测试接口

```bash
curl -s http://127.0.0.1:8000/v1/models
```

```bash
curl -s http://127.0.0.1:8000/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"model":"qwen2.5-7b","messages":[{"role":"user","content":"你好，请用一句话介绍你自己。"}],"max_tokens":128,"temperature":0.7}'
```

当前服务未设置 API Key，仅用于这台机器上的本地测试，不要直接暴露到公网。

## 可观测性：Prometheus + Grafana

监控组件通过 Docker Desktop 的 WSL2 后端运行，vLLM 仍在 WSL Ubuntu 的本机 Python 环境中运行。

```bash
cd ~/vllm-ops-lab/monitoring
docker compose up -d
docker compose ps
```

- Prometheus：http://localhost:9090， Targets 页面为 http://localhost:9090/targets
- Grafana：http://localhost:3000，本地实验账号为 `admin / admin`
- 仪表盘位置：**Dashboards → vLLM Ops → vLLM Overview**

![Grafana 仪表盘](docs/images/grafana-overview.png)

`docker-compose.yml` 启动两个容器：

- `prom/prometheus:v3.17.0`：每 2 秒抓取 `host.docker.internal:8000/metrics`
- `grafana/grafana:12.4.2`：自动加载 Prometheus 数据源和仪表盘配置

监控栈使用的端口只绑定在 `127.0.0.1`；默认密码仅适用于本地学习，不应直接暴露到公网。

仪表盘包含七个面板：

| 面板 | 观察内容 |
|---|---|
| Running and Waiting Requests | 运行中与排队中的请求数 |
| KV Cache Usage (Peak) | 所选时间范围内 KV Cache 使用率峰值 |
| Prefix Cache Hit Rate (Peak) | 前缀缓存命中率峰值 |
| Token Throughput | Prompt 与生成 token 的每秒速率 |
| Finished Requests per Second | 按结束原因统计的请求速率 |
| TTFT | 首 token 延迟的 P50、P95 与均值 |
| Inter-Token Latency | 相邻输出 token 间隔的 P95 与均值 |

我们使用每轮 20 个并发的聊天请求做了持续负载观察，看到等待请求增加、KV Cache 峰值约 1.1%、TTFT 升至约 2 秒、Inter-Token Latency 升高，但完成原因仍以 `stop` 为主。详细说明、PromQL 查询示例和运维要点见 [`monitoring/README.md`](monitoring/README.md)。

告警规则位于 [`monitoring/prometheus/alerts.yml`](monitoring/prometheus/alerts.yml)：

- `VLLMTargetDown`：`up{job="vllm"} == 0` 持续 30 秒 → critical
- `VLLMRequestsWaiting`：`vllm:num_requests_waiting > 0` 持续 15 秒 → warning

两条规则都完成了 `Inactive → Pending → Firing → Inactive` 的实测；当前告警只在 Prometheus 页面显示，尚未连接 Alertmanager 发送外部通知。

## 当前服务配置

| 参数 | 值 | 作用 |
|---|---|---|
| 模型别名 | `qwen2.5-7b` | API 请求中的 `model` 字段 |
| 端口 | `8000` | OpenAI 兼容接口端口 |
| 最大上下文 | `8192` tokens | 为 12GB 显存预留空间 |
| 显存利用上限 | `0.85` | 限制 vLLM 的显存预算 |
| 最大并发序列 | `8` | 控制同时调度的序列数 |

全部配置见 [`configs/vllm.env`](configs/vllm.env)。

## 性能基线

测试条件：`Qwen2.5-7B-Instruct-AWQ`，随机合成输入 256 tokens、输出 128 tokens，每组 20 条请求，`temperature=0`、`ignore-eos`、`seed=42`。每组测试前重启服务，避免前缀缓存影响结果。

| 并发 | 输出吞吐 (tok/s) | 总吞吐 (tok/s) | 请求吞吐 (req/s) | 平均 TTFT (ms) | P99 TTFT (ms) | 平均 TPOT (ms) |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 128.03 | 384.09 | 1.00 | 71.82 | 82.61 | 7.30 |
| 2 | 254.51 | 763.52 | 1.99 | 103.27 | 145.76 | 7.10 |
| 4 | 456.05 | 1368.15 | 3.56 | 201.54 | 266.25 | 7.25 |
| 8 | 658.93 | 1976.79 | 5.15 | 372.10 | 482.14 | 7.55 |

80 条请求全部成功，没有失败。

主要结论：

- 并发 1→8 时，输出吞吐从 128.03 提升到 658.93 tok/s（约 5.15 倍），但新增并发的收益逐渐减小。
- 平均 TPOT 保持在 7.10～7.55 ms/token，单请求生成速度较稳定。
- 平均 TTFT 从 71.82 ms 上升到 372.10 ms；并发 8 时 P99 TTFT 为 482.14 ms。
- 低延迟优先选并发 1～2；平衡选择约 4；追求吞吐可选 8。

完整方法、原始指标、P99 TPOT 和局限性见 [`benchmarks/baseline.md`](benchmarks/baseline.md)。

复现：

```bash
~/vllm-ops-lab/scripts/run-benchmark.sh
~/vllm/.venv/bin/python ~/vllm-ops-lab/scripts/summarize-benchmarks.py
```

## 故障复盘

首次启动时遇到：

```text
RuntimeError: Engine core initialization failed. See root cause above. Failed core proc(s): {}
```

向上查看日志后找到真正根因：

```text
torch._inductor.exc.InductorError: RuntimeError: Failed to find C compiler.
```

原因是 Ubuntu 未安装 C/C++ 编译器，Triton 初始化时需要编译 C 扩展。执行 `sudo apt update && sudo apt install -y build-essential` 后重新启动，服务正常就绪。

完整排查过程、时间线和改进项见 [`docs/incident-001-missing-c-compiler.md`](docs/incident-001-missing-c-compiler.md)。

## 学习词汇表

AI Infra 常用名词（TTFT、P95、KV Cache、PagedAttention、投机解码、CUDA、Docker、Kubernetes、SLI/SLO 等）的通俗解释见 [`docs/ai-infra-glossary.md`](docs/ai-infra-glossary.md)。

## 排错速记

- 只看到 `Engine core initialization failed` 时，要继续向上找第一条 `Traceback` 或真实异常
- `Failed to find C compiler`：安装 `build-essential`，检查 `gcc --version` 和 `g++ --version`
- 端口被占用：运行 `sudo ss -ltnp | grep :8000` 查占用进程
- 服务不健康：先运行 `status-vllm.sh`，再查看 `tail -n 50 ~/vllm-ops-lab/logs/vllm.log`
- 修改配置后：运行 `stop-vllm.sh`，再运行 `start-vllm.sh`

## 后续可以继续做的事

- 在压测时同时记录 GPU 利用率与显存，定位并发 8 之后的瓶颈
- 接入 DCGM / node exporter，补充 GPU 温度、功耗、显存和主机指标
- 接入 Alertmanager 发送告警通知，并定义 SLI/SLO
- 用更真实的 ShareGPT 或业务数据集复测
- 进行 Docker 镜像化和 Kubernetes 部署练习

## 说明

这是一个单机、单 GPU 的学习项目，压测是小样本的合成负载，不代表生产环境的完整评估。配置中的路径按当前 WSL 用户目录设置，迁移到其他机器时需要调整。
