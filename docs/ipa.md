# 极氪车主手记 · iPhone 安装与续签

[**下载 1.4.0 Duo Beta 2 IPA（构建 7）**](https://github.com/whitedragon6/zeekr-owner-journal/releases/download/v1.4.0-beta.2/ZeekrOwnerJournal-1.4.0-beta.2-unsigned.ipa) · [发布说明](https://github.com/whitedragon6/zeekr-owner-journal/releases/tag/v1.4.0-beta.2) · [返回项目](../README.md)

需要 iOS 17 或更高版本。**安装时需要自行签名**，请保留 `.ipa` 后缀。1.4.0 包含嵌入式框架，签名工具需要一并签署。手机直连仅指安装后的车况采集。希望保留旧版的车友可[下载 1.2.0 未签名 IPA（仅 Mac 同步）](https://github.com/whitedragon6/zeekr-owner-journal/releases/download/v1.2.0/ZeekrOwnerJournal-1.2.0-unsigned.ipa)。

- **只有 Windows 或不想编译** → [用电脑导入 IPA](#电脑安装)。到期前用同一台电脑重新签。
- **已有可用的 LocalDevVPN** → [用 SideStore 在手机续签](#手机续签)。第一次装 SideStore 仍需电脑。
- **有 Mac，想用 Apple 的工具** → [用 Xcode 编译源码](../README.md#安装到-iphone)。已有 Xcode 版的车友建议沿用原方式。

> **先确认下载条件。** 截至 2026-12-23，[SideStore 安装说明](https://docs.sidestore.io/docs/installation/prerequisites)仍要求 LocalDevVPN。核对时中国大陆和美国 App Store 都查不到该应用（ID 6755608044）。如果手机上没有这个工具，建议先走[电脑安装](#电脑安装)。只有 iPhone 且没配过签名工具，这两种方式都需要先用一次电脑。

**先看演示就够了。** 新装后可以查看模拟车况，不用登录极氪。1.4.0 可在手机上[直接登录副账号](../README.md#手机直连)。旧版或选择 Mac 模式时，需[在自己的 Mac 上运行同步助手](../Collector/README.md)并开启 iCloud 云盘。

1.4.0 Duo Beta 2 安装包为 `ZeekrOwnerJournal-1.4.0-beta.2-unsigned.ipa`，共 60,457,083 字节。重新签名前的 SHA-256 为 `7ea4c38ff3cab27ca6827f10b593db5497243bb12262e294d092b02b20e141b5`。本版已做本地临时签名检查，尚未通过第三方签名工具实机安装验证。

## 开始前

- [免费个人签名](https://developer.apple.com/help/account/basics/about-your-developer-account/)有效期为 **7 天**，同一设备最多同时安装 3 个此类 App。用 SideStore 时，它和车主手记各占一个。续签只延长可打开的时间，更新版本要重新下载 IPA。
- iloader 和 SideStore 都是第三方工具。只在自己的可信设备上操作。若不希望向第三方工具提供 Apple 账户信息，选 Xcode。不要把密码、验证码、证书、设备配对文件或车辆配对码发给别人。
- **出现 Revoke 或「撤销证书」先停下。** [撤销证书会使关联描述文件失效](https://developer.apple.com/help/account/certificates/revoke-a-certificate)，可能影响同一账户签过的其他 App。已有开发项目或自动续签时，先确认影响范围。
- **升级前别删旧版。** 沿用原账户、安装工具和应用标识。切换签名可能出现第二个图标或丢失原配对。「更多 → 备份与恢复」只覆盖部分数据，不含自动车况、配对信息、原生月报、导入行程和座驾照片。备份文件未加密，请保存在自己控制的地方。

<details>
<summary>核对 1.4.0 Duo 试用包的 SHA-256</summary>

在下载目录执行对应命令，结果应与上方校验值一致，大小写可忽略。只校验重新签名前的原包。

Mac 终端

```sh
shasum -a 256 ZeekrOwnerJournal-1.4.0-beta.2-unsigned.ipa
```

Windows PowerShell

```powershell
Get-FileHash .\ZeekrOwnerJournal-1.4.0-beta.2-unsigned.ipa -Algorithm SHA256
```

</details>

<details>
<summary>核对旧版 1.2.0 文件和 SHA-256</summary>

文件名为 `ZeekrOwnerJournal-1.2.0-unsigned.ipa`，共 43,244,304 字节。以下命令在下载目录运行，适用于重新签名前的原包。

Mac 终端

```sh
shasum -a 256 ZeekrOwnerJournal-1.2.0-unsigned.ipa
```

Windows PowerShell

```powershell
Get-FileHash .\ZeekrOwnerJournal-1.2.0-unsigned.ipa -Algorithm SHA256
```

忽略大小写，结果应为 `bc75ccefe043dc6381c5cabb9fc55e74d9ae2e09c42f854e57c76cfecba08021`。不一致就停止安装，从本项目发布页重新下载。

</details>

## 电脑安装

先把对应版本的 IPA 下载到**电脑**。已装好 SideStore 且能刷新的车友可以[直接去手机端导入](#导入到手机)。

<img src="ipa-computer.svg" width="480" alt="iloader 操作示意。登录自己的 Apple 账户，选择 iPhone，在快捷安装中点导入 IPA。">

1. 从 [iloader 官网](https://iloader.app/)获取 macOS 或 Windows 桌面版。Windows 识别不到手机时，看[SideStore 准备步骤的 Windows 页签](https://docs.sidestore.io/docs/installation/prerequisites)，核对 iTunes 或 Apple 设备驱动。
2. 用数据线连接并解锁自己的 iPhone，核对电脑后点「信任」。在 iloader 登录用于签名的 Apple 账户，选中这台手机。
3. 在「快捷安装」点 **导入 IPA（Import IPA）**，选刚下载的文件。等待签名、安装完成。走这条路径无需安装 SideStore 或 LocalDevVPN。
4. [完成手机上的信任与开发者模式设置](#手机上的首次确认)，点开「极氪车主手记」。新装后在座驾页看到演示数据，即可先试用。

**怎么续签？** 免费账户建议第 5 天设个提醒。用原账户和同一份 IPA 重复第 2、3 步。确认工具提示完成、原图标能打开、原数据还在。若出现第二个图标，先保留两个，检查签名账户与应用标识。这条路径依赖电脑，不能靠手机后台自动续签。

## 手机上的首次确认

两种安装方式都可能遇到以下提示。已完成的项目可跳过。

1. 在「设置 → 通用 → VPN 与设备管理 → 开发者 App」中，只信任刚才自己用于签名的账户。按提示允许并重启。
2. 在「设置 → 隐私与安全性 → [开发者模式](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)」开启，重启后解锁并再次确认。开启会降低部分系统安全保护。若没有该项，先确认电脑端已完成安装和配对。

## 手机续签

适合已有可用 LocalDevVPN 的用户。**安装、更新、刷新时都要连接 Wi-Fi，并让 LocalDevVPN 处于已连接状态**。如果工作 VPN 不能中断，请使用电脑安装。

### 首次配置 SideStore

1. 在电脑上按[SideStore 官方安装步骤](https://docs.sidestore.io/docs/installation/install)连接并解锁手机，在 iloader 登录签名账户、选中设备，选择 **SideStore（稳定版）**。
2. 完成[手机上的首次确认](#手机上的首次确认)。连接 Wi-Fi，打开 LocalDevVPN 点 Connect。打开 SideStore，使用与 iloader 相同的签名账户登录。
3. 进 **My Apps**，先点 **SideStore 自己那一行右边的天数**。刷新时可能回到主屏幕，稍等几秒再打开。确认已刷新，再导入车主手记。

<img src="ipa-sidestore.svg" width="480" alt="SideStore 操作示意。先点 SideStore 右侧天数刷新，再点 My Apps 左上角加号导入，之后点 Refresh All 并检查两个应用的有效期。">

### 导入到手机

1. 将[本版 IPA](https://github.com/whitedragon6/zeekr-owner-journal/releases/download/v1.4.0-beta.2/ZeekrOwnerJournal-1.4.0-beta.2-unsigned.ipa) 保存到 iPhone 的「文件」。
2. 在 SideStore 打开 **My Apps → 左上角 ＋**，从「文件」中选这个 IPA，等安装完成。回到主屏幕打开「极氪车主手记」。
3. 回到 My Apps 点 **Refresh All**。分别看 SideStore 和极氪车主手记的剩余天数。刚装好通常已显示 7 天，当天看不出变化时，隔天再验证。

### 自动续签

**先手动刷新成功，再设置自动化。** 后台运行受网络和系统调度影响，建议保留第 5 天的检查提醒。

<img src="ipa-refresh.svg" width="480" alt="自动化示例。选择每天在家连 Wi-Fi 的时间，确保 LocalDevVPN 已连接，运行 SideStore 的 Refresh All Apps，隔天检查两个应用。">

1. 在 SideStore 的 Settings 打开 **Background Refresh**。在 iPhone「设置 → 通用 → 后台 App 刷新」中允许 SideStore 后台刷新。系统可能择机尝试续签。
2. 想固定时间尝试，打开系统「快捷指令 → 自动化 → ＋ → 特定时间」，选一个每天通常连着 Wi-Fi 的时间，选择「立即运行」。部分系统显示为[关闭「运行前询问」](https://support.apple.com/zh-cn/guide/shortcuts/apd602971e63/ios)。
3. 新建空白自动化，搜索 **SideStore**，添加 **Refresh All Apps**。如果平时没有连接 LocalDevVPN，并且系统「设置 VPN」动作中能选到它，在刷新动作前先添加「连接 LocalDevVPN」。若没有这项，确保计划运行时已连接。核对目标，避免切换其他 VPN。
4. 第一次在前台运行，处理系统确认。**隔天核对**两个应用的剩余天数是否都回到约 7 天。只看到快捷指令运行通知，还不能确认续签成功。如果动作缺失、失败或天数没恢复，回到 My Apps 手动点 Refresh All。已有[快捷指令失败、手动可刷新的个案](https://github.com/SideStore/SideStore/issues/1613)。

### 过期或失败怎么办

| 现象 | 先做什么 |
| --- | --- |
| 车主手记打不开，SideStore 能开 | 确认 Wi-Fi 和 LocalDevVPN 已连，点 My Apps → Refresh All。如果列表里没有车主手记，用原账户再导入原 IPA。 |
| SideStore 也过期 | 用电脑和原账户重新安装 SideStore，先刷新它自己。别先卸载车主手记。 |
| 报配对文件错误 | 按[设备配对文件恢复指南](https://docs.sidestore.io/docs/advanced/pairing-file)连接电脑，在 iloader 的 Manage Pairing File 给 SideStore 重新放置配对文件。它与车主手记的 43 位车辆配对码用途不同。 |
| 显示应用数或 App ID 达到上限 | 检查已有开发版应用及 My Apps 中 App ID 的到期时间，参考[官方错误说明](https://docs.sidestore.io/docs/troubleshooting/error-codes)。不要反复申请新证书。 |
| 重装后显示「直连已暂停」 | 先核对当前设备与账户，进入「更多 → 自动同步 → 清除旧会话并重新登录」，确认后自行登录。系统重装前删除的数据不会因此恢复。 |
| 能打开，但一直是演示或车况没变化 | 签名已经能用。直连版核对[手机读取时间和车辆上报时间](../README.md#手机直连)。Mac 模式按[同步检查步骤](../README.md#连接自己的-mac)排查。 |

**核对范围**　1.4.0 已通过包结构、文件校验与本地临时试签检查。图为操作示意，菜单参考 [iloader](https://github.com/nab138/iloader/tree/v2.4.5)、[SideStore](https://github.com/SideStore/SideStore/tree/0.7.0-alpha) 和[官方常见问题](https://docs.sidestore.io/docs/faq)。本项目尚未完成上述第三方工具的真机安装和跨日自动续签测试。
