# 开发说明

在 Apple Silicon Mac 上准备 Xcode Command Line Tools、Python 3、Git 和 Node.js 24 或 26，建议安装 ripgrep。从源码根目录运行命令。

| 入口 | 职责 |
| --- | --- |
| main.swift、RelayView.swift、RelayComposer.swift | 应用启动、工作台和输入区 |
| Coordinator*.swift、Routing.swift | 协调任务、执行、Git 和额度显示 |
| WorkbenchController.swift、WorkbenchGit.swift、FileLinkResolver.swift | 工作台状态、Git 差异和文件链接解析 |
| JobModels.swift | 任务、步骤、工作区、用量与持久化数据模型 |
| Ledger.swift、PendingResults.swift、UntrackedBackup.swift | 本地存储、写入失败恢复及未跟踪文件备份 |
| agent-host.mjs、brain.mjs、bridge.mjs | 模型进程、协作步骤及通信 |
| tool-traces.mjs、host-tools.mjs | 工具事件归并、批量读取和工具描述 |
| quota.mjs、deepseek.mjs、dsh.mjs | 用量和服务适配 |

- 在 Linux 或 macOS 上运行 bash tests/check-portable.sh 可验证版本、SQLite 写入顺序、Node 语法、打包清单和模拟回归。该入口无需 Swift 图形环境。
- 快速检查版本用 python3 -B scripts/check_release.py。RELEASE 对应公开标签的数字部分，VERSION 为应用版本，BUILD 为构建号。
- 构建用 bash build.sh。输出位于 dist/Nixia.app，只做本地临时签名。串行编译器使用内存保护，内存紧张时会提前停止。
- 可选回归检查用 python3 -B tests/serial.py。包括 Node 测试、模拟执行器和 Swift 工作台检查。安装了 Antigravity 时还会检查交接逻辑。请在图形桌面会话中运行，测试预览图无需提交。
- 不要同时运行测试和构建。发布时只收录源码、文档和必要素材，排除本机配置、缓存、日志和生成物。反馈请用虚构任务复现。
