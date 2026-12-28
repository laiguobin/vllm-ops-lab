# AI Infra 常用名词词汇表（入门版）

这份词汇表按“现在就会用到 → 以后会用到”的顺序整理。定义尽量用日常类比，不要求先把所有词背下来；遇到不认识的词再回来查即可。

## 0. 最先需要掌握的 15 个词

| 名词 | 用大白话解释 | 为什么重要 |
|---|---|---|
| **Token（词元）** | 模型处理文字的最小单位，可能是一个字、一个词或词的一部分 | 计费、上下文长度、吞吐和显存都要用 token 计量 |
| **TTFT** | Time To First Token，首 token 延迟：从发出请求到收到第一个字的时间 | 决定用户“等多久才开始看到回答” |
| **TPOT** | Time Per Output Token，首 token 之后平均每个输出 token 的时间 | 决定回答“写得多快”，数值越小越流畅 |
| **ITL** | Inter-Token Latency，相邻两个输出 token 的时间间隔 | 观察流式输出是否卡顿；普通逐 token 输出时与 TPOT 接近 |
| **吞吐量（Throughput）** | 系统每秒能处理多少工作，通常是 tokens/s 或 req/s | 衡量“服务总共能产出多少” |
| **P95** | 把所有请求延迟从小到大排，95% 的请求不超过的那个值 | 看“慢请求有多慢”，比平均值更能反映用户体感 |
| **Prefill（预填充）** | 一条请求到来时，并行处理整个输入 prompt，建立 KV Cache | 主要影响 TTFT |
| **Decode（解码）** | 逐个生成输出 token 的过程 | 主要影响 TPOT 和生成吞吐 |
| **KV Cache** | 缓存已经算过的 token 的 Key/Value，后续生成时不用重复算 | 占显存，会随上下文长度和并发增加 |
| **连续批处理（Continuous Batching）** | 不等一批请求全部结束，完成一个就补进新请求，GPU 持续工作 | 提高吞吐；同时会带来排队和延迟变化 |
| **Prefix Cache（前缀缓存）** | 多个请求的开头相同时，复用已经算好的前缀 KV Cache | 降低重复前缀的 TTFT 和计算量；vLLM 按 block 管理 |
| **量化（Quantization）** | 用更低的数值精度保存模型权重，比如 FP16 → INT4 | 减少显存占用、提高速度，但可能有精度损失 |
| **CUDA** | NVIDIA 的 GPU 计算平台/接口；PyTorch、vLLM 的 GPU 运算依赖它 | 驱动、CUDA 版本、PyTorch wheel 是否兼容很重要 |
| **显存（VRAM）** | GPU 自己拥有的内存，用来放权重、KV Cache、中间结果等 | 本机 12GB 显存决定能装多大模型、开多大上下文 |
| **并发（Concurrency）** | 同一时间正在处理的请求数量，不是 QPS，也不是总请求数 | 调并发会在吞吐和延迟之间做取舍 |

### P95 再解释一次

假设有 100 个请求的 TTFT，从小到大排序：

- 第 50 个是 **P50**，也叫中位数
- 第 95 个是 **P95**，约 95% 的请求都比它快，约 5% 比它慢
- 第 99 个是 **P99**，更接近最慢的用户体验

平均值会被极端值拉高或拉低，**P95/P99 更擅长发现长尾用户体验变差**。样本太少时 P95 不可靠。

## 1. LLM 推理基础

| 名词 | 解释 |
|---|---|
| **模型参数（Parameters）** | 模型里可学习的数字。`7B` 表示约 70 亿个参数。参数量决定权重大小和大致需要的显存/算力 |
| **推理（Inference）** | 用训练好的模型生成回答，不再更新权重；vLLM 做的是推理 |
| **训练（Training）** | 用数据反复计算损失、更新模型参数；需要多卡时常用 DDP、FSDP、DeepSpeed |
| **Prompt / Completion** | 输入给模型的提示文本 / 模型生成的结果 |
| **上下文窗口（Context Window / max-model-len）** | 模型一次能“看到”的最大 token 数，通常包含输入和输出；本机设为 8192 |
| **Tokenizer（分词器）** | 把文本转换成 token ID 以及反向还原的工具；每个模型有自己的 tokenizer |
| **自回归（Autoregressive）** | 每次根据已有内容预测下一个 token，再把新 token 加回去继续预测；逐字生成就是这样 |
| **权重（Weights）** | 模型训练得到的参数数值；以文件形式保存在模型目录中 |
| **精度 / 数据类型** | 每个参数用多少位存储。FP16/BF16 是 16 位浮点，INT8/INT4 是 8/4 位整数，FP8 是 8 位浮点；位数越低越省显存，但可能损失精度 |
| **Batching（批处理）** | 把多个请求放在一起计算，提高 GPU 利用率；批越大并不总是越快，延迟可能变高 |
| **PagedAttention** | vLLM 的 KV Cache 管理方法：把缓存切成固定大小的 block，像操作系统分页一样按需分配，减少碎片并支持共享 |
| **Chunked Prefill（分块预填充）** | 把很长的 prompt 分成多块处理，并在期间穿插 decode，避免长输入把其他请求卡住 |
| **MoE（Mixture of Experts，混合专家）** | 模型有很多专家网络，但每个 token 只激活少数几个；要区分“总参数量”和“激活参数量” |
| **Dense 模型** | 每个 token 基本都会使用全部参数，与 MoE 相对 |
| **OOM（Out of Memory）** | 内存或显存不够导致的错误；要区分 GPU OOM 和系统内存 OOM |
| **PD 分离（Prefill/Decode Disaggregation）** | 把预填充和解码放在不同的 GPU/节点池，各自优化；更复杂，通常用于大规模服务 |
| **Goodput（有效吞吐）** | 在满足延迟/成功率目标的前提下，每秒完成的有效请求数 |

## 2. 量化、压缩与加速

| 名词 | 解释 |
|---|---|
| **AWQ** | Activation-aware Weight Quantization，一种 4-bit 权重量化方法。`Qwen2.5-7B-Instruct-AWQ` 是官方量化后的模型，不是我们现场量化的 |
| **GPTQ** | 另一种常见的训练后量化方法，也常产生 INT4 权重；不同实现和硬件上的速度/精度不同 |
| **GGUF** | 更多用于 llama.cpp 等生态的单文件模型格式及量化格式；不是 vLLM 的首选格式 |
| **FP8** | 8 位浮点精度；对 GPU 架构有要求，老显卡不一定支持原生 FP8 加速 |
| **权重仅量化（Weight-only quantization）** | 只量化模型权重，激活值仍用较高精度；AWQ/GPTQ 常见于此 |
| **KV Cache 量化** | 把 KV Cache 用更低精度保存，以减少显存；可能影响生成质量 |
| **投机解码（Speculative Decoding）** | 先用便宜的小模型/规则快速猜出几个后续 token，再让大模型一次性验证。猜对的部分直接接受，猜错则重算；猜测准确时能加快输出，准确率低时可能没有收益甚至变慢 |
| **MTP（Multi-Token Prediction）** | 让模型一次预测多个未来 token 的训练/推理思路，用于加速生成 |
| **FlashAttention** | 优化注意力计算内存访问的 GPU 内核技术，降低显存占用并加速 |

## 3. GPU、CUDA 与硬件

| 名词 | 解释 |
|---|---|
| **GPU** | 图形处理器；其大量并行核心特别适合矩阵计算，因此用于深度学习 |
| **VRAM（显存）** | 显卡上的专用内存。本机 RTX 3080 有 12288 MiB（约 12GB） |
| **显存带宽** | 每秒能从显存读/写多少数据；大模型 decode 往往受它影响 |
| **SM（流多处理器）** | NVIDIA GPU 的基本计算单元，里面有 CUDA Core 和 Tensor Core |
| **CUDA Core / Tensor Core** | 普通并行计算单元 / 专门加速矩阵运算的单元 |
| **计算能力（Compute Capability）** | GPU 架构版本，比如 RTX 3080 是 8.6（sm_86）；编译好的 GPU 内核需要支持对应架构 |
| **GPU 驱动（Driver）** | 操作系统与显卡之间的底层软件。Windows 装驱动，WSL 使用它，不需要再装一套 Linux 驱动 |
| **CUDA Runtime** | 应用运行时需要的 CUDA 库。PyTorch cu132 wheel 自带运行时，`torch.version.cuda` 显示 13.2 |
| **CUDA Toolkit** | 开发 CUDA 程序用的工具包，含编译器 nvcc、调试工具等。运行预编译的 vLLM 通常不需要单独安装 |
| **CUDA UMD** | CUDA User Mode Driver，驱动里的用户态 CUDA 组件；`nvidia-smi` 显示 13.5 表示驱动支持的上限，不代表已经安装 Toolkit |
| **cuDNN / cuBLAS** | NVIDIA 的深度学习算子库 / 矩阵线性代数库，很多框架在底层调用它们 |
| **nvidia-smi** | NVIDIA 驱动提供的命令行工具，用来查看 GPU、显存、驱动、温度、进程等状态 |
| **GPU 利用率** | GPU 在某段时间内有多忙。100% 只说明 GPU 在干活，不代表服务一定正常，也不代表瓶颈一定是计算 |
| **ECC** | 显存纠错机制；常见于数据中心 GPU，可检测/纠正部分显存位错误 |
| **MIG** | 把一张数据中心 GPU 切成多个隔离的小实例；面向 A100/H100 等，RTX 3080 不支持 |
| **MPS** | NVIDIA 多进程服务，让多个进程共享同一张 GPU 的计算资源 |
| **GPU-PV** | GPU 半虚拟化，WSL2 通过它使用 Windows 显卡驱动提供的 GPU 能力 |
| **PCIe / NVLink** | 连接 GPU 与其他硬件的总线 / NVIDIA 的高速 GPU 间互联。RTX 3080 不支持 NVLink，多卡训练更依赖高速网络 |
| **NCCL** | NVIDIA 的集合通信库，用于多 GPU/多节点之间交换梯度或数据，常见操作有 AllReduce、AllGather |
| **AllReduce** | 多个 GPU 把各自数据求和并让所有 GPU 得到相同结果，例如同步梯度 |
| **RDMA / InfiniBand / RoCE** | 远程直接内存访问 / 高性能网络技术，多机多卡训练常用，用来降低 GPU 之间的通信延迟 |
| **DCGM** | NVIDIA Data Center GPU Manager，用来采集 GPU 指标和诊断问题；DCGM Exporter 可以把 GPU 指标提供给 Prometheus |

## 4. Linux、进程与网络

| 名词 | 解释 |
|---|---|
| **WSL2** | Windows Subsystem for Linux 2，在 Windows 上运行的真实 Linux 内核虚拟机；Ubuntu 22.04 就是运行在 WSL2 上的发行版 |
| **发行版（Distro）** | Linux 的不同打包版本，如 Ubuntu、Debian、CentOS |
| **进程（Process） / PID** | 正在运行的程序实例 / 它的进程号。后台启动 vLLM 后，我们把 PID 写入 `vllm.pid` |
| **守护进程（Daemon）** | 在后台长期运行、不依赖当前终端的服务进程；生产里常由 systemd 等管理 |
| **进程状态 / 退出码** | 进程是否运行、上次命令成功（0）还是失败（非 0）；服务巡检脚本会根据这些信息判断 |
| **信号（Signal）** | 系统发给进程的通知。`SIGTERM` 请求优雅退出，`SIGKILL` 强制结束，`SIGINT` 通常对应 Ctrl+C |
| **nohup / `&`** | 忽略终端挂断信号 / 把命令放到后台执行；我们用它们启动 vLLM |
| **`kill -0 PID`** | 只检查进程是否存在，不真的发终止信号 |
| **systemd** | Linux 的服务管理器，支持开机自启、自动重启、日志等；生产环境常用它管理长期服务 |
| **环境变量 / 虚拟环境** | 程序运行时读取的键值配置 / 隔离 Python 包版本的目录；本项目用 `~/vllm/.venv` |
| **端口（Port）** | 一台机器上区分不同服务的数字。vLLM 用 8000，Prometheus 用 9090，Grafana 用 3000 |
| **localhost / 127.0.0.1 / 0.0.0.0** | 指本机 / 仅监听本机回环 / 监听所有网卡。容器里的 localhost 指的是容器自己 |
| **TCP / HTTP** | 可靠的网络传输协议 / 建立在 TCP 之上的应用层请求响应协议 |
| **API（接口）** | 程序之间约定好的交互方式；vLLM 提供 OpenAI 兼容的 HTTP API |
| **OpenAI 兼容 API** | 请求格式和路径与 OpenAI 接口相似，客户端可以较容易切换；常用 `/v1/chat/completions`、`/v1/models` |
| **`host.docker.internal`** | Docker 容器访问宿主机的特殊域名。Prometheus 容器用它访问 WSL 里的 vLLM |
| **端口映射** | 把宿主机端口转发到容器端口，例如 `127.0.0.1:9090:9090` |
| **反向代理 / 负载均衡** | 位于服务前面的入口，负责转发请求、TLS、鉴权、限流或把请求分给多个实例 |
| **DNS / TLS** | 域名解析 / 加密的 HTTPS 通信 |
| **NAT / 端口转发** | 地址转换 / 把外部端口的流量转给内部服务，WSL 与 Windows 之间也会用到 |

## 5. 容器、Docker 与 Kubernetes

| 名词 | 解释 |
|---|---|
| **容器（Container）** | 带有隔离运行环境的进程，共享宿主机内核，比虚拟机更轻量 |
| **镜像（Image）** | 创建容器的只读模板，包含程序、依赖和启动命令 |
| **Dockerfile** | 构建 Docker 镜像的文本说明书，比如从哪个基础镜像开始、复制什么文件、运行什么命令 |
| **Registry（镜像仓库）** | 存放和分发镜像的地方，如 Docker Hub；镜像源镜像（Mirror）是它的代理缓存 |
| **Volume（数据卷）** | 容器外部的持久化目录；容器删除后数据还可以保留。我们用它存 Prometheus 和 Grafana 数据 |
| **Docker Compose** | 用一个 YAML 文件描述并启动多个容器，如 Prometheus + Grafana |
| **namespace / cgroup** | Linux 的隔离机制：namespace 隔离资源视图，cgroup 限制 CPU、内存等资源 |
| **Kubernetes（K8s）** | 容器编排平台，用来在多台机器上部署、扩缩容、更新和调度容器 |
| **Cluster / Node / Pod** | 集群 / 一台工作机器 / K8s 最小调度单位，一个 Pod 可包含一个或多个容器 |
| **Deployment / Replica** | 声明式管理 Pod 的运行方式和数量，例如保持 3 个副本；支持滚动更新和回滚 |
| **Service / Ingress** | Service 为一组 Pod 提供稳定访问入口 / Ingress 提供集群外部的 HTTP 路由 |
| **ConfigMap / Secret** | K8s 中保存普通配置 / 敏感信息（密码、令牌）的对象 |
| **readinessProbe / livenessProbe** | 就绪探针决定 Pod 是否能接流量 / 存活探针发现卡死并触发重启 |
| **requests / limits** | 给 Pod 请求的最小资源 / 允许使用的最大资源 |
| **调度器（Scheduler）** | 根据资源需求决定 Pod 放到哪个节点；GPU Pod 还需要节点暴露 GPU |
| **Device Plugin / GPU Operator** | 让 K8s 发现、分配 GPU 的组件 / NVIDIA 提供的一整套 GPU 节点管理组件 |
| **HPA** | Horizontal Pod Autoscaler，根据指标自动增加或减少副本数 |
| **Helm** | K8s 应用的包管理器，用模板和 values 管理一套资源 |
| **滚动更新 / 回滚 / 金丝雀 / 蓝绿** | 发布新版本的不同策略：逐步替换 / 退回旧版本 / 先让少部分流量试新版本 / 两套环境切换流量 |

## 6. 监控、告警与 SRE

| 名词 | 解释 |
|---|---|
| **Metrics（指标）** | 可汇总的数字，如请求数、延迟、显存使用率 |
| **Logs（日志）** | 程序运行过程中的文字事件记录，用来排查具体原因 |
| **Traces（链路追踪）** | 追踪一个请求经过多个服务的调用路径和每段耗时；本项目目前还没接入 |
| **Prometheus** | 开源监控系统，定时从服务拉取指标，存成时间序列，并提供 PromQL 查询 |
| **Exporter（导出器）** | 把原本不提供 Prometheus 格式数据的系统转换成 `/metrics` 格式的小程序，如 node exporter、DCGM exporter |
| **Scrape / Target** | 抓取一次指标 / 被抓取的目标端点，例如 `host.docker.internal:8000` |
| **Label / Series / Sample** | 标签是键值对（如 `model_name="qwen2.5-7b"`）/ 一个指标加一组标签形成一条时间序列 / 某个时间点的一个数值 |
| **PromQL** | Prometheus 的查询语言，用来选指标、筛选标签、算聚合和速率 |
| **Counter（计数器）** | 只增不减的累计值，如累计生成 token 数；重启可能归零 |
| **Gauge（瞬时量）** | 可升可降的当前值，如当前运行请求数、KV Cache 使用率 |
| **Histogram（直方图）** | 把数值按范围分桶计数，如 TTFT ≤ 0.5 秒、≤ 1 秒的请求数；用来估算 P50/P95/P99 |
| **`le`** | Histogram 标签，表示“小于等于”的桶边界，例如 `le="0.5"` |
| **`rate(...[1m])` / `increase(...[1m])`** | 取最近 1 分钟数据，计算每秒平均增长量 / 计算这 1 分钟的总增长量 |
| **`histogram_quantile(0.95, ...)`** | 根据直方图桶估算 P95 |
| **Grafana** | 可视化系统，从 Prometheus 查询数据，画成看板 |
| **Dashboard / Panel / Data source** | 仪表盘 / 仪表盘里的一个图表 / 数据源（本项目的 Prometheus） |
| **Provisioning（自动配置）** | 通过配置文件和 JSON 自动创建数据源和仪表盘，不必手动点击 |
| **告警规则（Alert Rule）** | 如 `up == 0` 的条件，持续指定时间后触发 |
| **Inactive / Pending / Firing / Resolved** | 不满足条件 / 条件成立但还没到 `for` 时长 / 已触发 / 条件恢复（Resolved 常由 Alertmanager 表示） |
| **Alertmanager** | 接收 Prometheus 告警，负责去重、抑制、分组，并发送邮件、聊天通知等 |
| **SLI / SLO / SLA** | 实际测量的服务质量指标 / 内部目标 / 对外协议承诺。例如 SLI 是实测 P95 TTFT，SLO 是“P95 ≤ 2 秒” |
| **SRE** | Site Reliability Engineering，可靠性工程；用软件工程方法做可用性、SLO、自动化和故障管理 |
| **Runbook / Postmortem / RCA** | 操作手册 / 故障复盘报告 / 根因分析（Root Cause Analysis） |
| **MTTR / MTBF** | 平均恢复时间 / 平均故障间隔时间 |
| **容量规划** | 根据请求量、上下文长度和硬件估算需要多少实例/显存/带宽 |

## 7. 分布式训练与平台

| 名词 | 解释 |
|---|---|
| **DDP** | Distributed Data Parallel，每张卡有一份完整模型，各自处理不同数据，再通过 AllReduce 同步梯度 |
| **FSDP / DeepSpeed** | 把参数、梯度、优化器状态切分到多卡，减少单卡显存占用，训练更大的模型 |
| **Megatron 并行** | 常见并行方式：数据并行（Data）、张量并行（Tensor）、流水线并行（Pipeline）等 |
| **张量并行（Tensor Parallelism）** | 把一层内的矩阵计算拆到多张卡，每层都要通信；适合单机多卡的大模型推理 |
| **流水线并行（Pipeline Parallelism）** | 把模型的不同层放到不同 GPU 上，像工厂流水线一样处理多个 micro-batch |
| **数据并行（Data Parallelism）** | 多份完整模型副本，各自处理不同请求或数据，常用于扩吞吐 |
| **AllGather / All-to-All** | 其他集合通信模式，All-to-All 常见于 MoE 专家并行 |
| **Checkpoint** | 模型权重和训练状态的存档，用于继续训练、恢复或部署 |
| **Slurm** | 常见的高性能计算作业调度器，管理 GPU 节点和训练任务队列 |
| **Ray** | 分布式计算框架，可调度 Python 任务、Actor 和 RL/推理工作负载 |
| **NFS / 对象存储 / 分布式文件系统** | 不同共享存储方式，用于数据集、模型和 checkpoint |
| **MFU** | Model FLOPs Utilization，模型实际算力占 GPU 峰值算力的比例，训练性能常用指标 |
| **CUDA Graph** | 把一串 GPU 操作记录下来一次性重放，减少启动开销；vLLM 用它优化 decode |

## 8. 项目里出现过的工具与术语

| 名词 | 解释 |
|---|---|
| **Bash / Shell** | Linux 的命令行外壳和脚本语言 |
| **uv / pip / venv** | Python 包管理器 / 包管理工具 / 虚拟环境工具；本项目用 uv 创建了 venv |
| **requirements.lock** | 锁定 Python 包精确版本的清单，便于复现环境 |
| **Git / GitHub / repository** | 版本控制系统 / 托管平台 / 仓库 |
| **commit / push / origin / main / remote** | 本地快照 / 把提交上传到远程 / 默认远程仓库别名 / 默认分支名 / 远程地址 |
| **PAT（Personal Access Token）** | GitHub 的访问令牌，可代替密码用 HTTPS 推送；按需授权，不要泄露或提交进仓库 |
| **YAML / JSON** | 常见的配置文本格式；YAML 用缩进表示层次，JSON 用花括号和逗号 |
| **Docker mirror（镜像加速源）** | Docker Hub 的代理缓存；本机网络直连 Docker Hub 超时，使用了 DaoCloud 的公共镜像源 |
| **`$__rate_interval`** | Grafana 查询变量，按时间范围和采集间隔自动选择合适的 `rate()` 窗口 |
| **block / block_size** | PagedAttention 管理 KV Cache 的固定大小块；本项目启动日志显示 64 个 token/block |
| **`up{job="vllm"}`** | Prometheus 内置可用性指标，抓取成功为 1，失败为 0 |
| **`for: 30s`** | 告警条件连续成立 30 秒后才进入 Firing；本次练习的规则用它避免短暂抖动误报 |

## 9. 遇到新词时的读法

1. 先用一句话定位它属于哪类：**硬件、模型推理、监控、容器/K8s、网络/系统、分布式训练**。
2. 只记住“它解决什么问题”，不急着背英文全称。
3. 把它和当前项目里的一个实际例子绑定，例如：
   - P95 → 你查询到的 TTFT P95 ≈ 2.105 秒
   - KV Cache → 峰值只用了 1.1%
   - Prefix Cache → 58 token 太短不命中，174 token 命中 128
   - block_size → 64 tokens
4. 遇到不懂的新词，直接问“这个词管什么？在我们项目里对应哪里？”，不用等到理论全部学完再动手。
