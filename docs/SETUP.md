# 首次使用

## 1. 运行环境

预编译包以 Apple Silicon 和 macOS 15 为目标。需安装支持内置 node:sqlite 的 Node.js，建议 Node.js 24 或 26。应用从下面两个路径依次查找 Node。

- /opt/homebrew/bin/node
- /usr/local/bin/node

如需编译，请准备 Xcode Command Line Tools 和 Python 3。Git 工作区功能需要 Git。安装 ripgrep 可以加速内容搜索。

## 2. 选择服务

| 入口 | 当前查找位置 |
| --- | --- |
| Codex | /Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex |
| AGY | /opt/homebrew/bin/agy、~/.local/bin/agy 或本地 Gemini Brain 的 runtime/bin/agy |
| DSH | /Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh |
| DeepSeek API | ~/.config/nixia/secrets.json |

原生入口使用各自的本机登录状态。应用内 Brain 是阶段编排器，实际运行前需要配好所选阶段的服务。模型可用性由供应商决定。

## 3. 可选的 DeepSeek API

如果只使用本机客户端，可跳过此步骤。该密钥仅供公开版读取，不沿用原先 Gemini Brain 插件的密钥文件。

在包含 scripts 文件夹的目录中执行以下命令。脚本不联网，输入不回显，若文件已存在则停止。

~~~bash
python3 -B scripts/configure_deepseek.py
~~~

密钥以本机明文 JSON 存放，字段为 dsf_api_key。文件必须由当前用户所有且仅本人可读写（0600）。不要将文件放进项目、截图或反馈中。更换密钥前先移走原配置；撤销授权需在服务商侧操作。自动 AI 标题与自动上下文压缩默认关闭。

## 4. 数据与权限

- 本机任务、恢复文件、用量和未跟踪内容备份位于 ~/Library/Application Support/NixiaPublic/。
- 应用日志位于 ~/Library/Logs/NixiaPublic/，临时工作树和附件位于 ~/Library/Caches/NixiaPublic/ 下。
- 客户端连接会使用本机已登录账号。额度监控可能读取 Codex 会话日志和 AGY 摘要等本地信息并请求服务端余额。模型请求会携带你发送的内容及按当前权限提供的上下文。没有随包分发测试机器的数据。
- 首次体验可选择关闭工程访问或只读模式。涉及写文件、执行命令或宽松模式时，先检查权限和仓库状态。不要把额度提示当成硬性费用上限。

## 5. 启动失败时

先检查架构、macOS 版本和 Node 路径。如果 macOS 拒绝打开未公证的应用，不必关闭系统保护，可检查源码后执行 bash build.sh 自行构建。若某一模型不可用，先在对应客户端完成登录并确认命令行程序存在。
