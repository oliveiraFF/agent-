#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dst="$PWD/build/QA.app"
ditto "build/个人控制台.app" "$dst"
rm -rf "$dst/Contents/Resources/Web"
mkdir -p "$dst/Contents/Resources/Web"
cp Web/* "$dst/Contents/Resources/Web/"
plutil -replace CFBundleIdentifier -string org.agentconsole.desktop.Test "$dst/Contents/Info.plist"
swiftc -swift-version 5 -D QA -target arm64-apple-macos14.0 -framework Cocoa -framework WebKit Sources/*.swift Tests/QA.swift -o "$dst/Contents/MacOS/Console"
codesign --force --sign - --identifier org.agentconsole.desktop.Test "$dst"
fixture="$PWD/build/kb-fixture"
rm -rf "$fixture"
mkdir -p "$fixture/03_Wiki/参考" "$fixture/01_Raw"
printf '# 孤立条目\n\n用于验证图谱中隐藏孤立条目。\n' > "$fixture/03_Wiki/参考/孤立条目.md"
cat > "$fixture/03_Wiki/深色卡片.md" <<'MD'
---
title: 深色卡片风格参考
tags: [设计, 参考]
why: 做深色界面时快速找配色
date: 2026-11-20
---

# 深色卡片

深色背景下用低对比边框，主色只出现在一处。

- 背景 #111113
- 卡片 #1c1c1e

引用：[[另一个条目]]
MD
cat > "$fixture/03_Wiki/另一个条目.md" <<'MD'
---
title: 另一个条目
tags: 前端
why: 双链跳转的落点
date: 2026-11-18
---

被引用的条目，带一个外部链接：[示例](https://example.com/a?b=1&c=2)。
MD
cat > "$fixture/01_Raw/无前言.md" <<'MD'
# 无前言条目

这篇没有 front matter，用来验证标题回退和正文检索。
MD
KB_DIR="$fixture" CONSOLE_USAGE_FIXTURE="$PWD/Tests/usage-fixture.json" /usr/bin/python3 -c 'import subprocess,sys; r=subprocess.run([sys.argv[1]],timeout=55);sys.exit(r.returncode)' "$dst/Contents/MacOS/Console" | tee build/qa.log
grep -q 'QA COMPLETE' build/qa.log
grep -q 'PERSISTED 1 1' build/qa.log
env -u KB_DIR -u CONSOLE_USAGE_FIXTURE -u AGENT_CONSOLE_DASHBOARD_URL -u AGENT_CONSOLE_WORKBENCH_SCRIPT \
  CONSOLE_QA_BLANK=1 /usr/bin/python3 -c 'import subprocess,sys; r=subprocess.run([sys.argv[1]],timeout=30);sys.exit(r.returncode)' \
  "$dst/Contents/MacOS/Console" | tee build/qa-blank.log
grep -q 'CLEAN START COMPLETE' build/qa-blank.log
