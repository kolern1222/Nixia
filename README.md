<p align="center">
  <img src="assets/expressions/expression-01.png" width="132" alt="妮夏桌宠">
</p>

<h1 align="center">Nixia · 妮夏</h1>
<p align="center"><strong>一个工作区，多条模型链路，一只留在桌面的小龙。</strong></p>
<p align="center">macOS 15+　·　Apple Silicon　·　SwiftUI + Node.js　·　v0.4.9.9 Preview</p>

妮夏把桌宠、任务队列和多模型协作放在同一款 Mac 应用里。你可以让一个模型拟方案，另一个模型挑问题，再把确认后的执行计划交给工程模型。也可以始终只用一个模型。

[快速开始](#快速开始) · [已知问题](KNOWN_ISSUES.md) · [版本说明](RELEASE_NOTES.md) · [配置与数据](docs/SETUP.md) · [开发说明](docs/DEVELOPMENT.md) · [审查报告](docs/RELEASE_AUDIT.md)

## 关于 AI 生成代码与项目成熟度

本项目的构想、设计思路与开发方向由人类提出，代码主要由 AI 生成。除内存优化与极少部分架构调整外，人类的参与以提出思路、提供导向和反馈为主。

Nixia 目前仍处于预览阶段。不能保证代码或项目行为完全可靠，也不适合作为正式生产工具依赖；距离能够稳定、安全地正式使用仍有很长的距离。请在可恢复的测试环境中谨慎体验，并阅读已知问题与审查报告。

![使用模拟数据渲染的 Brain 工作台](docs/workspace.png)

*工作台预览使用合成任务与模型目录。实际可用的模型由本机客户端和账号决定。*

## 从一次任务开始

假设你要给一个已有项目增加导出功能。先选一个测试仓库，以只读方式让模型列出入口和影响范围。把方案和验收条件勾选为上下文，让另一位模型审阅。确认范围后，你可以手动放行执行，最后在变更面板逐文件查看差异。

| 使用时机 | 妮夏提供的功能 |
| --- | --- |
| 只想问一句 | 桌宠入口、快捷对话、额度概览 |
| 希望多个模型接力 | 手动选择工作流、指定历史材料、附带文件与图片 |
| 复杂任务需要把关 | Brain 分阶段处理验收标准、设计、审阅、执行与复核，支持暂停和修订 |
| 比较不同实现 | 并行分支、单路停止、分叉重试，可选 Git Worktree 隔离 |
| 长任务容易被打断 | 本地 SQLite 分步保存、失败重试、异常中断提示与恢复文件 |
| 想控制消耗 | 显示可获取的额度及用量，按需压缩上下文，由用户选择何时切换模型 |

## 快速开始

1. 准备 Apple Silicon Mac、macOS 15 或更新版本，以及 Node.js 24 或 26。应用会从 **/opt/homebrew/bin/node** 或 **/usr/local/bin/node** 启动 Node。仅在终端中可用的版本管理器路径可能无法被识别。
2. 从 Releases 下载 **Nixia-v0.4.9.9-macOS-arm64.zip**，解压并将 **Nixia.app** 放到应用程序目录。已有同名应用时先保留原件。此预览包仅有本地临时签名，未经 Apple 公证。若系统拦截，建议检查源码并按下文自行构建。
3. 打开妮夏，先选择一条已配置的模型链路，以关闭工程访问或只读模式发送一条短消息。仅浏览界面不需要提供 DeepSeek 密钥。实际请求需要对应的服务和额度。

### 可选服务

| 入口 | 准备工作 |
| --- | --- |
| Codex | 已登录的本机客户端，且能找到兼容的 Codex CLI |
| Antigravity / AGY | 支持 ACP 的 agy 程序及本机登录状态 |
| DeepSeek API | 自行配置密钥。公开版仅启用 Flash 路线 |
| DSH | 已安装并登录 DeepSeek Harness，使用其本机 CLI |

服务可以单独配置。多模型 Brain 需要当前方案中各阶段对应的服务均可用。**不包含任何账号、密钥、免费额度或模型权重。**

### 从源码构建

安装 Xcode Command Line Tools、Python 3、Node.js 和 Git。进入解压后的源码目录，执行以下命令。

~~~bash
bash build.sh
open dist/Nixia.app
~~~

应用包可单独移动，仍依赖外部 Node.js 和你选择的模型服务。构建不会替换已安装应用。需要接入 DeepSeek 时，可在源码目录执行以下命令，按提示输入自己的密钥。

~~~bash
python3 -B scripts/configure_deepseek.py
~~~

## 使用边界

- 对话和部分执行记录保存在本机。调用外部模型时，会发送请求所需的提示、上下文、附件或工具结果。额度监控会读取相关本地记录，也可能查询服务端。
- Turbo、完整原生权限及虚拟机宽松模式可能允许读取、修改文件和执行命令。请先用测试仓库验证。Git 快照无法覆盖所有文件和外部操作。
- 这是公开预览版。请在提交反馈前阅读 [已知问题](KNOWN_ISSUES.md)，不要上传真实密钥、完整聊天记录、任务数据库或原始日志。

## 致谢与授权

桌宠源自 [codex-dragon-pet](https://github.com/778262/codex-dragon-pet)。随附其 [MIT 许可原文](licenses/codex-dragon-pet-MIT.txt)。本预览包的代码与素材来源说明见 [NOTICE.md](NOTICE.md)。
