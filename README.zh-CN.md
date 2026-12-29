# LidFox

[![macOS tests](https://github.com/13982720426/lidfox/actions/workflows/test.yml/badge.svg)](https://github.com/13982720426/lidfox/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

让 MacBook 合盖后成为可长期远程访问的无人值守工作站，并在电量不足时主动休眠，为下次使用保留电量。

[English](README.md) · [默认配置](config/config.conf) · [参与贡献](CONTRIBUTING.md) · [安全说明](SECURITY.md)

当前为实验性命令行版本，无图形界面。守护进程以管理员权限运行，会修改全局休眠设置。请保持通风，放进背包前暂停守护。系统休眠时远程连接会中断，插电也未必会唤醒电脑。首次使用请在电脑旁验证。

## 为什么选择 LidFox？

大多数合盖工具偏向临时、手动会话；LidFox 专为**长期无人值守的远程工作站**场景设计：

* **自动纠正**：系统或外部进程重置 `SleepDisabled` 时自动恢复，无需每天手动重开会话。
* **低电量主动休眠 + 深度节能**：有电或电量高于阈值时持续在线；低于阈值且合盖时自动开启低电量模式、关闭 Power Nap，并在宽限期后主动休眠。
* **开盖/插电自动恢复**：重新开盖或接通电源后，自动还原原始电池配置（`lowpowermode` / `powernap`）。
* **过热保护**：热压力达到 `serious` 或 `critical` 时自动解除防休眠，降温后自动恢复。

## 默认行为

- 插电或电量高于 20% 时，每 5 秒检查防休眠状态并纠正偏差，同时保持显示器唤醒请求。开盖时也会生效。
- 未插电且电量不高于 20% 时，开盖允许正常睡眠。合盖时保存电池配置，开启低电量模式、关闭 Power Nap，等待 10 秒复查后请求休眠。
- 开盖或插电后，守护进程在系统恢复运行后的下一轮检查中恢复电池配置。后台唤醒后默认等待 30 秒复查。
- 热压力达到 serious 时解除防休眠，降到 fair 或更低后恢复。程序不修改网络唤醒和 TCP 保活，无法保证远程软件一定能连接。

## 开发和测试

需要 macOS 和 Xcode Command Line Tools。原策略在 M4 MacBook Air 上开发，独立版安装流程仍待实机验证。

```sh
make test
./src/lidfox validate config/config.conf
```

以上命令不需要管理员权限，不会注册系统服务。测试使用模拟时钟、电源、合盖状态和休眠操作。可在 [src/lidfox](src/lidfox) 查看守护逻辑，在 [tests/policy.sh](tests/policy.sh) 添加场景。

## 安装和管理

只在可信目录构建并审查代码后安装，首次建议使用测试机。安装会立即启动服务并设置开机运行。安装器发现 LidGuard 系统服务文件会停止安装。不要同时运行多个防休眠工具。

```sh
sudo ./scripts/install.sh
fox=/Library/PrivilegedHelperTools/org.lidfox.daemon/lidfox
"$fox" status
sudo "$fox" pause
sudo "$fox" resume
```

用管理员权限修改安装目录中的 config.conf，运行 `"$fox" validate` 校验。配置自动重载，升级保留已有配置。设置 `ENABLE_DEEP_SAVE=0` 可保留主动休眠并关闭电池配置切换。节能期间手动修改这两项可能在恢复时被覆盖。

## 排查与卸载

主日志和电量分段统计位于 `/var/log/lidfox.log`、`/var/log/lidfox-battery.log`。默认每份 1 MiB，保留 5 份历史归档。显示器诊断工具独立运行，不采集屏幕内容。按实际时间修改下面的示例。

```sh
./build/display-monitor --once
pmset -g log | awk -v start="2026-01-01 22:00:00" -v end="2026-01-02 08:00:00" -v lang=zh -f tools/sleep-report.awk
```

报告按已配对事件统计，电量读数可能滞后。定时任务时间匹配仅供参考，跨时区或夏令时切换的时长可能不准。公开问题前请删去设备信息、用户路径和私人日志。

```sh
sudo /Library/PrivilegedHelperTools/org.lidfox.daemon/lidfox uninstall
```

卸载删除已安装的配置，恢复安装前的休眠开关，保留日志和安装备份。若服务异常退出，全局防休眠设置可能残留。停止服务后如需紧急允许睡眠，可执行 `sudo pmset -a disablesleep 0`。确认电池配置恢复前请保留安装目录里的 deep.original。
