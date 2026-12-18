# agent-

面向 macOS 的本地 Agent 协作控制台。可在 Git Worktree 中派发任务、收集补丁、做独立审核，并在任务卡片记录模型实测用量。

## 构建和启动

需要 Apple Silicon、macOS 14 或以上，以及 Xcode Command Line Tools。

    Scripts/build.sh
    open build/个人控制台.app

## 导入自己的配置

- 在「模型入口」选择「本机检测并导入」，或用「手动添加」配置 Agent。DeepSeek API Key 可在「通用设置」配置。
- 在「知识库」选择自己的 Markdown 或 Obsidian 目录。
- 在「通用设置」按需填写运维看板地址。浏览器工作台可用 AGENT_CONSOLE_WORKBENCH_SCRIPT 指定自己的接入脚本。

首次启动时，任务、账户、账单和知识库均为空。配置与凭据保存在当前用户的 Library/Application Support/AgentConsole。请将这些文件留在本机。

应用构建后，终端可通过 build/个人控制台.app/Contents/Resources/console-cli 提交和查看协同任务。使用 --help 查看参数。
