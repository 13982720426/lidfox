# Compatibility and validation · 兼容性与验证

[English guide](README.md) · [中文使用说明](README.zh-CN.md) · [Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md)

**LidFox is experimental.** Hardware compatibility varies by Mac model, macOS version, display configuration, and power source. A passing simulation is not a hardware test.

**LidFox 仍为实验版本。** 兼容性随机型、macOS 版本、显示器和供电方式而异。模拟测试通过不代表实机行为已验证。

## Evidence · 已有记录

| Build / 版本 | Environment / 环境 | Evidence / 证据 | Scope / 范围 |
| --- | --- | --- | --- |
| v1.3.0 | MacBook Air M4 · macOS 版本未记录 / OS not recorded | 维护者此前报告 / maintainer report | 安装、升级、两段节能、主动休眠、开盖恢复、Watchdog / install, upgrade, two-stage saving, active sleep, lid-open restoration and Watchdog |
| `dc42128` · 2026-12-29 | macOS 15.4 · arm64 | `make test` 通过 / passed | Swift 构建目标、语法、两个 plist、配置及四组模拟测试；未安装服务或触发休眠 / build targets, syntax, both plists, config and four simulated suites; no service installation or real sleep |
| `v1.4.0` RC (`c2d0068`) · 2026-12-29 | macOS 15.4 · arm64 | `make test` 通过 / passed | 干净构建、10 组自动化测试、513 项双引擎对照及应用签名完整性检查；未执行全新安装和真实休眠 / clean build, 10 suites, 513-case parity and ad-hoc app signature integrity; no clean install or real sleep |
| `v1.4.0` 首次发布 / initial release (`d85b60c`) · 2026-12-29 | macOS 15.4 · arm64 | `make test` 通过 / passed | 正式标签独立构建、10 组自动化测试、513 项双引擎对照及应用临时签名完整性检查；未执行真实安装和休眠 / release tag build, 10 suites, 513-case parity and ad-hoc app signature integrity; no real install or sleep |
| `v1.5.0` (`4abab20`) · 2026-12-30 | macOS 15.4 · arm64 | `make test` & `build-pkg.sh` 通过 / passed | macOS 13.0 目标编译、10 组自动化测试（95 项策略含 2% 回差与携带模式、6 场景锁屏状态机、8 项整数校验、513 项对照）及 `.pkg` 打包；未执行真实低版本系统测试 / macOS 13.0 target build, 10 suites, and `.pkg` packaging; no real macOS 13/14 hardware test |
| `v1.6.0` · 2027-01-01 | macOS 15.4 · arm64 | `make test`、`build-pkg.sh` 与整晚实机验证通过 / passed | macOS 13.0 目标编译、10 组自动化测试（本地 & `TZ=UTC`）、`.pkg` 打包及 M4 MacBook Air 16h 整晚实机（普通保活 6h51m 14.2%/h、深度节能 1h32m 9.8%/h、低电量休眠 7h20m -6%、插电与开盖恢复、零报错）/ macOS 13.0 build, 10 suites (local & UTC), `.pkg` packaging, and 16h overnight M4 test |

The M4 entry summarizes the project’s earlier report. It does not establish a clean-install baseline, the OS version, or particular display and remote-client combinations. Subsequent rows are independent automated test runs.

M4 一行沿用项目已有的实机结论，未记录是否为干净安装、系统版本、外接屏和远程客户端组合。其余记录为独立的自动化验证，不能据此补填首行的实机条件。

## Still to verify · 待验证

| Scenario / 场景 | What to record / 验收证据 |
| --- | --- |
| 干净安装与跨版本升级 / Clean install and upgrade | 记录起止版本、原始设置、配置是否保留、两个服务的 PID 与心跳是否稳定 / versions, baseline settings, config retention and service health |
| 卸载与失败回滚 / Uninstall and rollback | 分别核对服务状态、全局休眠开关与电池配置；仅有安装器提示不足以判定恢复成功 / verify service state, sleep switch and battery profile, not just installer output |
| 合盖远程访问 / Closed-lid access | 分别记录交流电与电池、有无外接屏、客户端及版本、熄屏与重连结果 / power source, display setup, client version, display sleep and reconnection |
| 其他芯片与系统 / Other hardware and OS releases | 分别记录 Intel、其他 Apple 芯片及 macOS 版本，未知不等于不支持 / test each combination; unknown does not mean unsupported |

## Recording a run · 实机记录模板

Use a test Mac you can reach locally. Keep one row per setup and scenario. Mark untested or inconclusive cases explicitly. Do not attach raw logs, serial numbers, account names or personal paths.

仅在可现场操作的测试机上验证。每个环境和场景单独记录一行，区分通过、失败、未测和无法判定。不要上传原始日志、序列号、账号或个人路径。

| Date, tag or commit / 日期与版本 | Model, chip, macOS / 机型与系统 | Power, lid, display, client / 测试条件 | Steps and expected result / 步骤与预期 | Observed result and restoration / 实际结果与恢复情况 |
| --- | --- | --- | --- | --- |
| YYYY-MM-DD · tag / commit | … | … | … | … |
