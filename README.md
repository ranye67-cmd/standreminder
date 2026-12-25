# StandReminder · 久坐提醒

一个极简的 macOS 菜单栏久坐提醒：**只在你活跃使用电脑时计时，满 60 分钟提醒一次；离开 5 分钟视为已经休息，回来后重新计时。**

使用 Swift + AppKit 编写，没有 Electron、没有账号、没有网络请求。只读取系统提供的“距上次键鼠输入多久”和锁屏状态；不截图、不记录按键内容。

## 行为

- 菜单栏显示一个站立小人图标；鼠标悬停看剩余时间，点开看当前状态
- 屏幕解锁，并且最近 120 秒内有键盘、鼠标或触控板输入 → 活跃时间开始累计
- 连续活跃满 60 分钟 → 系统通知 + 提示音
- 120 秒～5 分钟没有输入 → 暂停累计，保留已经累计的时间
- 没有输入满 5 分钟、锁屏满 5 分钟，或睡眠超过 5 分钟 → 已经起来活动过，累计清零，回来重新计 1 小时
- 到点提醒后自动开始下一轮 60 分钟

菜单里可以：

- 暂停计时 / 继续计时
- 重新开始计时
- 稍后 10 分钟提醒
- 修改提醒间隔：30 / 45 / 60 / 90 分钟（默认 60）
- 发送一条测试提醒
- 退出久坐提醒

## 隐私

程序只调用：

- `CGEventSource.secondsSinceLastEventType`：获得“距上次输入过了几秒”这一个数值
- `CGSessionCopyCurrentDictionary`：判断屏幕是否锁定

它**不截图、不读取屏幕内容、不记录按键、不访问磁盘或网络**。
它不需要辅助功能、屏幕录制、输入监控、完全磁盘访问等权限，只使用 macOS 的标准“通知”权限。

## 环境要求

- macOS 15 或更新版本（在 macOS 27.3.1 / Apple Silicon 上测试）
- Xcode Command Line Tools（提供 `swiftc`）
- 仅使用 AppKit、CoreGraphics、UserNotifications 这些系统框架

## 构建

```bash
git clone https://github.com/ranye67-cmd/standreminder.git
cd standreminder
./build.sh
```

构建结果是 `build/StandReminder.app`，使用本机 ad-hoc 签名。
计时逻辑的 18 项自测可以单独运行：

```bash
build/StandReminder.app/Contents/MacOS/StandReminder --selftest
```

## 安装

```bash
./install.sh
```

安装脚本会：

1. 把程序复制到 `/Applications/StandReminder.app`
2. 把登录自启动项放到 `~/Library/LaunchAgents/com.ranye.standup-reminder.plist`
3. 用 `launchctl bootstrap` 启动它

第一次启动时，macOS 会询问是否允许「久坐提醒」发送通知，请选择允许。

安装位置：

- 程序：`/Applications/StandReminder.app`
- 登录自启动：`~/Library/LaunchAgents/com.ranye.standup-reminder.plist`
- 运行日志：`~/Library/Logs/StandReminder.log`

## 卸载

```bash
./uninstall.sh
```

这会停止程序、移除自启动项并删除 `/Applications/StandReminder.app`。

## 文件结构

- `src/Engine.swift`：纯计时的状态机（也包含 `--selftest` 测试）
- `src/AppDelegate.swift`：菜单栏界面、系统空闲时间读取、通知
- `src/main.swift`：程序入口
- `src/Info.plist`：应用元数据
- `assets/AppIcon.icns`：应用图标
- `launchagent/com.ranye.standup-reminder.plist`：登录自启模板
- `build.sh` / `install.sh` / `uninstall.sh`：构建、安装、卸载

## macOS 26/27 的菜单栏显示问题

在 macOS 26/27 上，系统有时会把新建的 `NSStatusItem` 放到屏幕外。表现是进程在跑，但菜单栏看不到图标。
如果遇到，可以：

1. 打开 系统设置 → 菜单栏 → 菜单栏控制…，确认「久坐提醒」的开关是打开的（可切换一次开关）
2. 在终端执行 `killall ControlCenter`，让 Control Center 重新排布
3. 重新打开本程序

## License

MIT © 2026 ranye67-cmd
