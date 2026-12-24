# 故障复盘 001：首次启动 vLLM 时缺少 C 编译器

## 摘要

| 项目 | 内容 |
|---|---|
| 发生时间 | 2026-12-24 晚间首次启动服务时 |
| 影响 | vLLM 引擎初始化失败，服务无法启动 |
| 根因 | Ubuntu 缺少 C/C++ 编译器，Triton 无法编译所需的 C 扩展 |
| 修复 | 安装 `build-essential` 后重新启动 vLLM |
| 当前状态 | 已恢复，后续多次启动、状态检查和压测正常 |

## 现象

使用配置好的启动命令启动 vLLM 时，终端最后只显示：

```text
RuntimeError: Engine core initialization failed. See root cause above. Failed core proc(s): {}
```

这条信息只是父进程给出的汇总，真正的错误在更靠前的日志里。

## 排查过程

1. 重新运行启动命令，并保存完整输出：

   ```bash
   vllm serve ... 2>&1 | tee ~/vllm/serve.log
   ```

2. 在日志中筛选错误关键字：

   ```bash
   grep -n -iE 'error|exception|traceback|unsupported|killed' ~/vllm/serve.log | tail -n 60
   ```

3. 在更靠前的堆栈中找到第一条实质性异常：

   ```text
   torch._inductor.exc.InductorError: RuntimeError: Failed to find C compiler.
   Please specify via CC environment variable or set triton.knobs.build.impl.
   ```

4. 调用栈经过 `torch/utils/_triton.py`、`triton/backends/nvidia/driver.py`，
   最后在 Triton 的编译器查找逻辑 `_find_compiler` 中抛出错误。

5. 判断根因：这是新安装的 Ubuntu 环境，尚未安装 `gcc`、`g++` 等编译工具。
   vLLM 的 Triton 初始化需要编译 C 扩展，因此在引擎启动阶段失败。

## 修复

在 WSL Ubuntu 中安装编译工具：

```bash
sudo apt update
sudo apt install -y build-essential
```

验证：

```bash
gcc --version
g++ --version
```

然后重新启动 vLLM。日志出现：

```text
INFO: Application startup complete.
```

健康检查返回 `200`，聊天接口正常回答，说明服务恢复。

## 时间线（本机日志时间）

| 时间 | 事件 |
|---|---|
| 22:01:58 | 引擎初始化失败，子进程退出，父进程打印汇总错误 |
| 之后 | 保存并搜索完整日志，定位到 `Failed to find C compiler` |
| 之后 | 安装 `build-essential` 并验证编译器 |
| 22:06:48 | 重新启动，`Application startup complete` |

## 根因分析

这是“新环境缺少构建工具”导致的启动故障。vLLM 的核心权重加载和推理并不都需要从源码编译，但首次启动时，PyTorch/Triton 会为当前 GPU 编译部分 C 扩展和内核，因此需要宿主 Linux 环境中的 C 编译器。

## 做得好的地方

- 没有仅凭最后的汇总错误就重装 vLLM 或重新下载模型
- 保留了完整启动输出，能够向前追踪到第一条真实异常
- 根据错误直接安装缺失的系统包，修复路径明确
- 重启后进行了健康检查和实际推理验证

## 改进项

- [x] 在 README 的前置条件中明确写出需要 `build-essential`
- [x] 保存首次部署的环境版本和依赖清单
- [x] 把完整排查过程记录为文档，供下次复用
- [ ] 后续可在启动脚本中增加 `gcc`/`g++` 预检查，在新机器上更早给出安装提示

## 经验

1. “初始化失败”通常是外层汇总，**第一步是找到它上方最早的异常堆栈**。
2. 使用 `2>&1 | tee` 保存日志，比只截终端最后几行更可靠。
3. 遇到编译或内核错误，先区分是模型/权重问题、驱动问题、显存问题，还是缺少系统构建依赖。
4. 修复后不仅要看进程是否启动，还要检查 `/health` 和真实请求。
