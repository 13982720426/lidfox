# LidFox

[![macOS tests](https://github.com/13982720426/lidfox/actions/workflows/test.yml/badge.svg)](https://github.com/13982720426/lidfox/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

LidFox 让 MacBook 合盖后继续运行，方便长期远程访问。使用电池时，可以先降低功耗，再在电量不足时请求休眠，为下次使用保留电量。

[English](README.md) · [快速开始](#快速开始) · [兼容性与验证](COMPATIBILITY.md) · [默认配置](config/config.conf) · [安全与恢复](SECURITY.md)

> **v1.6.0 · 完整桌面应用 + PKG 安装包 + CLI 守护 + 只读 MCP 预览。** 守护进程以 root 身份运行，会修改全局休眠设置。请保持通风，放进背包前先暂停（或使用**携带模式**）并确认电脑能睡眠。休眠会中断远程连接，插电不一定能唤醒电脑。
>
> * **正式功能**：合盖保活、两段式深度节能与主动休眠（支持默认 2% 单向电量回差 `BATTERY_HYSTERESIS=2`）、过热保护、独立 Watchdog、`DISPLAY_MODE` 显示策略（`always-on` / `system` / `lid-off`）、携带模式（`lidfox travel`）、临时/限时保活倒计时（`lidfox timer`）、命令保活（`lidfox hold`）、应用/进程触发器（`TRIGGER_PROCESSES`）、定时计划（`SCHEDULE_MODE`）、合盖耗电与负载报告（`lidfox report` 与诊断页）、应用内 `.pkg` 下载校验更新、`/Applications/LidFox.app`（支持 `SMAppService` 登录自启与合盖瞬时锁屏 `⌘L`）、全局 `/usr/local/bin/lidfox` 命令及 `.pkg` 安装包。
> * **预览功能**：只读 stdio MCP 服务（`lidfox mcp`）。
> * **技术储备**：`LidFoxCore`、`LidFoxControl`、`LidFoxScheduler` 与 `LidFoxPower`（已独立编译并通过模拟测试，为后续原生 Swift 守护重构打基础）。

## 默认行为

守护进程默认每 5 秒检查一次，发现全局休眠开关 `SleepDisabled` 偏离策略时会尝试纠正。**允许休眠不等于立即睡眠**，发出请求也不等于系统已经睡着。

| 条件（未暂停，默认配置） | LidFox 的动作 |
| --- | --- |
| 插电，或电池电量高于 20% | 保持系统运行，同时请求显示器常亮，外接屏可能不会自动熄灭 |
| 电池电量 ≤ 20%，开盖 | 解除防休眠，取消待执行的低电量休眠，让系统决定何时睡眠 |
| 电池电量 ≤ 20%，合盖 | 解除防休眠，保存电池设置并尝试节能；等待 10 秒，条件仍满足才请求休眠 |
| 热压力达到 `serious` 或 `critical` | 无论是否插电都解除防休眠；降至 `fair` 或更低后重新判断 |

开盖或插电后，守护进程在系统恢复运行的下一轮检查中尝试还原电池设置。**开盖不会解除低电量保护。** 唤醒后若仍满足合盖低电量条件，默认等待 30 秒再复查。LidFox 不修改网络唤醒或 TCP 保活设置，也不能保证远程软件始终可连。

## 快速开始

### 1. 先模拟，不安装

需要 macOS 和 Xcode Command Line Tools。在仓库根目录用普通用户运行：

```sh
make test
./src/lidfox version
./src/lidfox validate config/config.conf
echo "Now drawing from 'Battery Power'
 -InternalBattery-0  20%; discharging;" | ./src/lidfox test
```

这些命令不会注册系统服务或修改电源设置。最后一条在默认配置下输出 `0 low_battery`，表示不应保活，不会真的让电脑睡眠。M4 MacBook Air 上已有部分实机验证，范围和待验证项见[兼容性记录](COMPATIBILITY.md)。

### 2. 安装（PKG 安装包或源码安装）

**方式一 — 下载 `.pkg` 安装包（推荐普通用户）：**

从 [GitHub Releases](https://github.com/13982720426/lidfox/releases) 下载 `LidFox-<version>-arm64.pkg`（可用 `.sha256` 校验）。安装器会将应用安装到 `/Applications/LidFox.app`、配置 `/usr/local/bin/lidfox` 全局命令、保留原有 `config.conf` 并启动双守护服务。

> **注意**：当前 `.pkg` 尚未经过 Apple 公证，首次打开时系统可能会拦截，请在 **系统设置 → 隐私与安全性** 点击 **仍要打开**。

**方式二 — 从源码编译安装：**

仅从可信且已审查的源码安装。先停用其他防休眠工具；安装器发现 LidGuard 的系统服务文件时会退出。**安装会立即启动两个服务，并设置开机运行。** 升级保留已安装的配置。请保留安装器输出的备份路径。

```sh
sudo ./scripts/install.sh            # 完整安装（加 --cli-only 仅装 CLI）
lidfox status                        # 全局命令 /usr/local/bin/lidfox
```

正常时可见 `Daemon=RUNNING`、`Watchdog=RUNNING` 和 `config=ok`。这说明进程与心跳正常，不代表远程连接已经通过验证。首次无人值守前，请在本机验证合盖连接、暂停和恢复。

### 3. 暂停、恢复或修改配置

安装后可在任意终端直接运行全局命令 `lidfox`。

| 想做的事 | 操作 |
| --- | --- |
| 暂停 / 携带 | `sudo lidfox pause`（需手动恢复）或 `sudo lidfox travel`（携带模式：立即释放防休眠，下次开盖自动恢复保活） |
| 恢复 | `sudo lidfox resume`，下一轮按当前供电、电量和热压力重新判断 |
| 修改阈值 | 在菜单栏「配置」页修改或切换预设（日常、远程、省电、长续航、服务器），或编辑 `config.conf` 后运行 `lidfox validate` |
| 显示与诊断（`v1.4+`） | 支持 `lidfox status --json`、`lidfox explain`、`lidfox doctor`、`lidfox doctor --export`、`lidfox display mode`、`lidfox display off`、`lidfox display wake`、`lidfox menu` 及 `lidfox mcp`（只读 MCP 预览）。`DISPLAY_MODE`：`always-on` 保活时保持屏幕亮（无外接屏远程推荐）；`system` 不阻止系统自动熄屏；`lid-off` 开盖保活、合盖释放显示保活请求。 |

配置会自动重载。`validate` 检查格式和取值，不负责应用更改。若 `status` 显示 `config=invalid`，请先检查有无重复键、未知字段或越界值。

暂停不会停止服务。暂停期间，守护进程仍会把外部改成的 `SleepDisabled=1` 纠正为 `0`，Watchdog 则跳过恢复。

## 两段式节能

合盖并使用电池时，节能起点为 `max(DEEP_SAVE_THRESHOLD, LOW_BATTERY_THRESHOLD)`，即 `status` 中的 `deep_threshold`。两个阈值默认都是 20%，所以默认同时触发。想提前节能，请修改已安装配置中的原有条目，不要重复添加：

```ini
DEEP_SAVE_THRESHOLD=40
LOW_BATTERY_THRESHOLD=20
```

按此示例，电量从 41% 降至 **40%** 时开启低电量模式、关闭 Power Nap，其他保护未触发时继续保活；降至 **20%** 时解除保活，宽限期后复查并请求休眠。若节能设为 10、休眠设为 20，仍从 20% 开始节能。默认配置 `BATTERY_HYSTERESIS=2` 启用 2% 单向回差：进入保护严格按阈值，退出需回升至 `min(100, 阈值 + 2%)` 以上（插电立即解除）。

`ENABLE_ACTIVE_SLEEP=0` 只关闭主动休眠请求，低电量时仍解除保活。`ENABLE_DEEP_SAVE=0` 只关闭电池配置切换。节能期间手动调整 `lowpowermode` 或 `powernap` 可能被纠正或在恢复时被原值覆盖。

## 监测与排查

- 刚唤醒时请等一轮心跳刷新再看 `status`。Watchdog 每 15 秒巡检一次。未暂停且主进程仍在时，心跳超时阈值为 60 秒加三个主循环间隔（默认共 75 秒），长时间采样中断后另有 30 秒唤醒宽限期。触发后尝试解除全局防休眠并恢复电池配置，**不保证恢复成功**。巡检日志位于 `/var/log/lidfox-watchdog.log`。
- 节能期间，每满 30 秒后在下一轮核对电池配置。应用节能设置失败最多额外重试三次，之后等待退出节能区间。恢复原值失败则保留快照并继续重试。
- 安装器核对版本、配置、两个进程的 PID 稳定性及 Watchdog 心跳是否推进。部署检查失败会尝试回滚，仍需核对服务与实际电源设置。

主日志和电量分段统计位于 `/var/log/lidfox.log`、`/var/log/lidfox-battery.log`，默认每份 1 MiB，保留 5 份归档。在图形会话中运行以下命令可查询主显示器状态和指定时段的睡眠记录，请替换示例日期：

```sh
./build/display-monitor --once
pmset -g log | awk -v start="2026-01-01 22:00:00" -v end="2026-01-02 08:00:00" -v lang=zh -f tools/sleep-report.awk
```

显示器工具不采集屏幕内容；去掉 `--once` 会持续写入 `~/Library/Logs/LidFox-display.log`。报告按已配对事件统计，电量读数可能滞后，跨时区或夏令时的时长可能不准。时间相近不能证明唤醒原因。`status` 包含近期日志，公开反馈前请删去设备标识、用户路径和私人信息。

## 卸载与应急恢复

卸载会停止两个服务，删除已安装的配置，并尝试恢复电池设置和**首次安装前**的休眠开关。日志和安装备份会保留。若原值为 `1`，卸载后仍可能禁止睡眠。

```sh
sudo /Library/PrivilegedHelperTools/org.lidfox.daemon/lidfox uninstall
```

若恢复失败，请保留安装目录里的 `deep.original` 和安装备份。确认服务已停止且确实需要允许睡眠时，才执行 `sudo pmset -a disablesleep 0`，再用 `pmset -g` 核对。该命令不会还原电池配置。详见[应急恢复步骤](SECURITY.md#safe-recovery)。

## 开发与参考

LidFox 最初是为了解决一个日常问题：合上 MacBook 后还能远程工作，拔掉电源后也不至于耗尽电量。项目采用 [MIT 许可证](LICENSE)。

同类项目示例：[jayden0903/LidOn](https://github.com/jayden0903/LidOn)、[aermin/LidGuard](https://github.com/aermin/LidGuard)。这些链接供了解其他方案；代码或素材的来源与许可需[单独记录](CONTRIBUTING.md#third-party-material)。

## 后续方向

- 原生 Swift 守护进程与 XPC 通信
- 基于任务租约的临时保活与定时调度
- 系统预约唤醒与安全关机
- 应用签名、公证与包管理分发

[变更记录](CHANGELOG.md) · [参与贡献](CONTRIBUTING.md) · [兼容性与验证](COMPATIBILITY.md)

完整安装或升级完成后会尝试在当前桌面用户会话启动菜单栏。无人登录时请登录后首次手动打开 App。CLI-only 安装跳过该步骤。

## 合盖诊断
菜单收起时每 30 秒完整刷新，展开时每 5 秒刷新。合盖锁屏保留事件监听及 5 秒兜底。守护进程仍遵循 CHECK_INTERVAL。
- /var/log/lidfox-battery.log 按电源和策略分段。normal 为常规保活，deep_save 为深度节能，low_battery 为低电量保护。sleep_or_gap 仅表示唤醒或采样缺口，不能单独证明休眠。delta 是结束减开始的电量百分点。
- /var/log/lidfox-load.log 仅在合盖保活时于首轮及其后约每分钟记录 CPU ≥20% 的前五个进程（短名、PID、CPU、RSS KiB），无人达标记 none。快照可能遗漏短峰值，不能直接归因耗电。限 root 和管理员读取，按现有日志策略轮转，MCP 的 lidfox_report 只返回进程名已脱敏的统计，诊断导出不包含原始负载日志。管理员可在守护安装目录创建 disable-load 空文件停采，移除后恢复。

在菜单栏「诊断」页打开或手动刷新最近合盖报告。报告依赖可用的 /usr/bin/python3。命令行支持 `lidfox report --last --lang zh` 和 `lidfox report --days 7 --json --redact`。分享前建议使用 --redact 隐藏进程名。

多日统计按结束时间选取过去 N × 24 小时内的完整日志段，净变化是各段电量变化之和，包含合盖充电。未结束的日志段暂不显示。旧版未分阶段的数据独立列出。至少有 10 次有效采样、同名进程命中至少 80% 时标记「高频」，同一采样内只计一次。无采样可能是没有读取权限或采集已关闭。

## 临时保活倒计时

在菜单栏「概览 → 临时保活」选择 15、30 分钟或 1、2、4、8 小时。菜单栏与命令行共享同一份系统倒计时，可从任一入口重设或取消。写操作需要管理员权限。

```bash
sudo lidfox timer start 2h
lidfox timer status
lidfox timer status --json
sudo lidfox timer cancel
```

- 支持 1 分钟到 24 小时的整数时长，例如 `45m`、`2h`。再次启动从当前时间重新计算。状态与解释的 JSON 均包含 `timer`，提供截止 Unix 秒、剩余秒数及恢复目标。
- 若希望仅保活两小时，先暂停守护，再启动倒计时。到期或取消后恢复暂停，允许系统按需休眠。原本正常守护的机器会继续按原策略运行。倒计时不会强制休眠或修改显示策略。
- 低电量、过热和深度节能策略照常生效。保护期间倒计时继续，到期后不补时。暂停、恢复或进入携带模式会取消倒计时，携带时无法启动。
- 守护进程在下一轮检查时应用更改。截止时间使用系统时钟，睡眠时间计入，重启或退出菜单栏不重置。倒计时不会唤醒已睡眠的 Mac。
- 菜单栏「临时保活」还提供 **「限时保活（到期允许休眠）」**，可在一次授权内同时完成暂停与倒计时设置。

## 命令保活、应用触发与定时计划

- **命令运行期间保活**：执行 `lidfox hold -- <command...>` 在命令运行期间保持唤醒（普通用户默认通过 `caffeinate -i` 防空闲休眠；使用 `sudo lidfox hold -- ...` 可在暂停状态下临时覆盖并启用合盖防休眠）。
- **应用 / 进程触发器（`TRIGGER_PROCESSES`）**：可在 **配置 → 高级设置 → 进程触发保活** 中通过 **「选择应用…」** 多选 `.app` 或手输进程名。当守护处于暂停状态时，检测到任一目标进程运行即自动临时保活，退出后恢复暂停。
- **定时计划（`SCHEDULE_MODE`、`SCHEDULE_START`、`SCHEDULE_END`）**：支持 `off`（关闭）、`quiet-hours`（指定时段内自动暂停，如 `23:00`–`07:00`）与 `work-hours`（仅在时段内保活），支持跨午夜。倒计时、`hold` 与进程触发仍可临时覆盖定时暂停；低电量、过热与携带模式始终优先。

## 应用内更新与自动发布

- 菜单栏底栏支持检查 GitHub `releases/latest`（展开时最多每 24 小时静默检测一次，也可手动点击「检查更新」）；发现新版本后点击 **「安装 `<version>`」** 会自动下载 `.pkg`、校验 `.sha256` 并拉起系统安装器。
- 推送 `v*` 标签会自动触发 [`.github/workflows/release.yml`](.github/workflows/release.yml) 运行 `make test`、构建 `.pkg` 与 `.sha256` 并发布到 GitHub Release。
