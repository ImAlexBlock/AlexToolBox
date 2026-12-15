# AlexToolBox

macOS 26+ 菜单栏工具，合并 Macouse 与 HeyMelodyBar：

- **鼠标**：Windows 指针模型（加速开关 + 1…11 档速度），写入 Apple HID 驱动读取的指针加速属性；可选反转滚轮，只作用于离散滚轮事件。
- **耳机**：OPPO / OnePlus 耳机私有 SPP 协议，切换自适应 / 降噪 / 通透 / 关闭。
- **额度**：OpenCode Go 的 5 小时 / 本周 / 本月用量，支持 API Key 与自动刷新；同一分区可切到 LynShen 中转站，用设备码登录多个账号，查看余额、RPM / TPM 与缓存命中率。

窗口用 SwiftUI `MenuBarExtra(.window)`，Liquid Glass（`glassEffect` / `GlassEffectContainer` / `.buttonStyle(.glass)`）与弹簧、matched-geometry 动画。

## 构建与运行

```bash
./build.sh                 # release → build/AlexToolBox.app → 固定证书签名（无证书时退回 ad-hoc）
open build/AlexToolBox.app
```

需要 Xcode 工具链（SwiftUI 宏插件不在 Command Line Tools 里）。`build.sh` 默认使用
`/Applications/Xcode.app/Contents/Developer`。

最低系统：macOS 26.0。首次启动需在「系统设置 → 隐私与安全性 → 蓝牙」授权。

## 测试

```bash
swift test
```

- `MouseControlTests`：加速表字节布局、驱动解码后的增益/断点、参数化曲线、档位倍率、目标选择。
- `HeadsetControlTests`：OPOv1 帧编码、LEB128、拆帧/分片、降噪位图、上报子模式映射。
- `UsageControlTests`：额度响应解析、百分比/重置时间、HTTP 错误映射、Keychain 读写。
- `RelayControlTests`：LynShen 设备码 / 令牌 / 账号 / 实时用量 / 计费解析，错误文案，账号与密钥存储往返。

## 结构

| 路径 | 内容 |
| --- | --- |
| `Sources/MouseControl/` | Windows 指针模型、加速表编码、HID 服务读写、快照/设置存储 |
| `Sources/HeadsetControl/` | OPO 协议编解码、RFCOMM 链路管理 |
| `Sources/UsageControl/` | OpenCode Go 额度客户端、响应解析、Keychain 存储 |
| `Sources/RelayControl/` | LynShen 中转站设备码登录、响应解析、账号与密钥存储 |
| `Sources/AlexToolBox/` | SwiftUI App、菜单栏 UI、鼠标/耳机/额度面板 |
| `Sources/MacouseSPI/` | 私有 IOKit SPI 声明 |
| `Tests/` | 四套 XCTest |

## 行为说明

- 鼠标设置只作用于外接鼠标，不改写内置触控板；没有外接鼠标时不做写入。
- 滚轮反转用 `CGEvent` tap 只反转 `isContinuous == 0` 的离散滚轮事件。触控板与 Magic Mouse 的连续滚动不经过这条路径；不写 `com.apple.swipescrolldirection`，不修改系统自然滚动设置。首次开启需要辅助功能权限。
- `build.sh` 用登录钥匙串里的第一张代码签名证书签名（`CODESIGN_IDENTITY` 可覆盖），只有找不到证书时才退回 ad-hoc。固定证书让钥匙串条目的 ACL 和辅助功能/蓝牙授权跨构建保留：ad-hoc 的 designated requirement 是 cdhash，每次构建都变，于是每次重装都要重新输入登录密码。
- 指针原值快照保存在 `~/Library/Application Support/AlexToolBox/originals.plist`，退出时恢复。
- 耳机通过 SDP UUID `0000079A-D102-11E1-9B23-00025B00A5A5` 识别已配对设备，通道号由 SDP 给出。
- 睡眠会关闭旧 RFCOMM 通道；唤醒后重置 SDP 缓存与退避并重新扫描。记住上次连接的耳机地址，SDP 暂不可用时仍可识别；8 秒后仍未连接则尝试一次 ACL 重连。
- 耳机首次打开 RFCOMM 可能超时，代码有次数上限与退避，避免打断 ACL 链路。
- 额度来自 `GET https://opencode.ai/zen/go/v1/usage`（Bearer API Key）。Key 只保存在本机登录钥匙串，
  只发送到 `opencode.ai`；页面打开时数据过期就立即刷新，之后每 60 秒刷新一次，面板关闭后仍每 5 分钟刷新，
  所以重新打开看到的是当前额度而不是上次打开时的数值。
- LynShen 中转走设备码登录（`/api/desktop/oauth/device` → 浏览器 `/oauth/authorize` → 轮询
  `/token`），不保存账号密码、不使用网页会话。设备密钥存本机钥匙串（service
  `dev.alexblock.alextoolbox.lynshen`，account 为网关用户 UUID），账号列表与选中项存
  UserDefaults。设备密钥只发送到 `www.lynshen.org` / `api.lynshen.org`（同一网关的两个主机名，
  互为备用）。余额、RPM / TPM、缓存命中率来自 `/me`、`/live-usage`、`/plan`，指标窗口固定 60 秒。
  网关对设备密钥不提供按模型统计，因此不显示「最常用模型」。同一账号重复登录覆盖旧密钥，不新增行。
