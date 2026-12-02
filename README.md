# CursorUsageBar

macOS 菜单栏应用：显示当前登录的 Cursor / Grok 账号用量。

## 功能

- 菜单栏常驻显示：`周用量% · Credit余额`
- **点击图标弹出紧凑下拉面板**（不是网页）：
  - 登录邮箱 / 套餐
  - Credit balance（剩余额度）
  - Token 用量（同时显示今日 / 最近7天 / 最近一月）
  - Weekly included usage
  - Additional usage（本月已用）
- 登录仅在需要时打开独立授权窗口
- 会话保存在 `~/Library/Application Support/CursorUsageBar/`
- 默认每 1 分钟自动刷新

## 要求

- macOS 14+
- Apple Command Line Tools（或 Xcode）

## 构建

```bash
chmod +x Scripts/build-app.sh
./Scripts/build-app.sh
open dist/CursorUsageBar.app
```

> 构建脚本使用 `swiftc` 直接编译（不依赖 SwiftPM），便于在仅安装 Command Line Tools 的环境打包。

## 使用

1. 启动后点击菜单栏文字（如 `Usage`）
2. 在下拉面板点「登录账号」，仅在授权窗口完成登录
3. 登录成功后回到下拉面板查看用量摘要

数据来自 `grok.com` dashboard 接口；完整网页请用面板里的「浏览器打开」。
