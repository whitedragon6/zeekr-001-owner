# 极氪车主手记 · v1.2.0

给极氪纯电车主做的 iPhone 用车助手。自己的 Mac 定时读取车况，加密后通过个人 iCloud 云盘同步到手机。配好一次，打开 App 就能看最近一次上报、回顾里程和估算用电，**日常不用截图、手填或导入月报**。

[**下载未签名 IPA**](https://github.com/whitedragon6/zeekr-owner-journal/releases/download/v1.2.0/ZeekrOwnerJournal-1.2.0-unsigned.ipa) · [**安装与续签图解**](docs/ipa.md) · [源码 ZIP（含 Mac 助手）](https://github.com/whitedragon6/zeekr-owner-journal/archive/refs/heads/main.zip) · [连接自己的 Mac](#连接自己的-mac) · [同步助手与排查](Collector/README.md)

<p align="center">
  <img src="docs/garage.png" width="31%" alt="座驾页，表显续航、电量和常用车控入口">
  <img src="docs/details.png" width="31%" alt="车况中心，车辆上报、Mac 读取和手机收到的时间，以及胎压与舱温">
  <img src="docs/auto-history.png" width="31%" alt="历史页，自动采集的不同上报、里程和电量变化">
</p>

以上均为合成数据预览。车辆插图、背景和图标由 AI 辅助生成。

## 开始前

**车主自制，非极氪官方应用，未获极氪授权或认证。** iOS 17 及以上可用。源码和 IPA 都需要自行签名。只看演示无需登录极氪，也无需安装同步助手。

- 自动同步需要一台能经常保持登录、唤醒和联网的 Mac，以及本人获授权的中国大陆极氪分享副账号。请先在极氪 App 确认副账号能看到目标车辆。
- 采集程序只请求车况，不发车控指令。**车厂没有为本项目签发独立的只读令牌**，登录会话可能拥有更广的账号权限。使用非官方客户端可能使同号掉线、受限或随接口变化失效。请先阅读[极氪汽车网络平台用户协议](https://zeekrlife-resource-web.zeekrlife.com/pages/zeekr/user/userAgreement.html)，对授权有疑问就停留在演示模式。
- 一次只支持一辆纯电车。老款 001、7X 等可填写实际车型和容量。车图默认为 001，配对后可换本机照片。名称只用于显示。车况字段和快捷指令取决于年款与账号权限，尚未逐车验证。

## 安装到 iPhone

**直接装 IPA**　按[图文教程](docs/ipa.md)在 Windows 或 Mac 上导入并签名，无需编译。已有可用 LocalDevVPN 的车友也可参考 [SideStore 手机续签步骤](docs/ipa.md#手机续签)。免费个人签名有效期为 7 天。已有安装请沿用原签名方式，别先卸载。

**用 Mac 和 Xcode 编译源码**

1. 在 Mac 解压[完整源码 ZIP](https://github.com/whitedragon6/zeekr-owner-journal/archive/refs/heads/main.zip)，用支持手机系统版本的 Xcode 打开 `Xingzhi001.xcodeproj`。目标系统为 iOS 17 及以上，建议使用带 iOS 26 或更新 SDK 的 Xcode。只看演示可选择 iPhone 模拟器，按 `⌘R`。
2. 真机安装时，用数据线连接并解锁 iPhone，按提示信任 Mac。在 Xcode → Settings → Apple Accounts 登录自己的 Apple 账户。
3. 点蓝色工程图标 → TARGETS → `Xingzhi001` → Signing & Capabilities，勾选 Automatically manage signing，Team 选自己的 Personal Team，Bundle Identifier 改成自己唯一的标识。选择这台 iPhone，按 `⌘R`。根据提示[开启开发者模式](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)，只信任自己构建的应用。
4. [免费个人团队的描述文件有效期为 7 天](https://developer.apple.com/cn/help/account/basics/about-your-developer-account/)。到期或从旧版升级时，先备份，保持同一 Apple 账户、团队和 Bundle Identifier，重新构建覆盖安装。别先卸载。

## 连接自己的 Mac

<img src="docs/start.png" width="245" align="right" alt="自动同步设置，填写车型、标称电池容量和配对码，再选择同步文件夹">

1. 如果只下载了 IPA，先在 Mac 上[下载并解压含同步助手的源码 ZIP](https://github.com/whitedragon6/zeekr-owner-journal/archive/refs/tags/v1.2.0.zip)。两台设备用同一 Apple 账户[开启 iCloud 云盘](https://support.apple.com/zh-cn/118443)。Mac 还需要 Python 3.11 或更新版本。
2. 在 Mac 双击 `Collector/车主手记.command`，选 **1 安装或更新并配对**，按提示验证分享副账号。等首份快照写好，复制终端里的 **43 位配对码**。它是解密密钥，别截图或转发。[Mac 安装详解](Collector/README.md#首次安装)
3. 在 iPhone 点首页「演示 · 连接 Mac」或「更多 → 自动同步」。填车型和本车标称电池容量，单位为 kWh，支持 10–250、最多两位小数。把配对码粘贴到保密输入框，别填短信验证码。
4. 点「选择同步文件夹并配对」，在「文件」中选 **iCloud 云盘 → 车主手记同步** 这个文件夹。不要选云盘根目录或单个 JSON 文件。校验并保存成功后自动退出演示，保留车库外观。

<br clear="right">

**怎么确认在自动更新？** 关掉安装终端，保持 Mac 醒着并联网。约 5–10 分钟后重新双击助手，选 **2 查看状态**，看「上次后台写入」有没有出现在安装之后。再打开 iPhone「座驾 → 车况」，核对三个时间。

| 看到的时间 | 含义 |
| --- | --- |
| 车辆上报 | 这份车况实际对应的时刻。停车时可能长时间不变。 |
| Mac 读取 | Mac 读到这份车况的时刻。同一次车辆上报可以被多次读取。 |
| 手机收到 | iPhone 最近一次成功保存新快照的时刻。重复检查同一个文件不会改写它。 |

Mac 每分钟检查是否到点，通常约 5 分钟采集一次，近期有里程或电量变化时可缩短到约 2 分钟。iPhone 回到前台后检查，停留前台时约每分钟再查一次。点「检查最新快照」只读云盘文件，不会唤醒车辆。详情见[后台验证、重配与故障排查](Collector/README.md)。

## 日常使用

- **历史**会积累不同时间的上报。相邻记录间隔不超过 10 分钟，连续行驶至少 20 km 且电量下降至少 10 个百分点，才有机会用于续航校准。短途或采集中断可能漏记。升级用户的旧手填记录会保留，自动采样单独统计。
- **补过去的记录是可选的。** 在「历史 → 导入」选择月报或单次行程的截图、录屏，也可按[月报模板](Examples/months.csv)或[行程模板](Examples/trips.csv)分别导入 UTF-8 CSV。用自己的数据替换示例行，核对后再保存。行程不会重复累加到月报。自动采集无法补出未观测的月份。
- **出行**按本车数据估算预留后可行驶里程。比如上次电量 70%，到达预留 15%，每 1% 实测能跑 4 km，则估算为 220 km。请结合上报时间、天气和实际路况，在车机核对后安排补能。
- **车控可不配置。** 配对只用于读快照，不授予车控权限。新安装默认未关联，演示模式和模拟器不会执行车控。

<details>
<summary>按需关联自己的 Apple 快捷指令</summary>

1. 在「座驾 → 全部车控」点加号，复制页面名称。在系统「快捷指令」中创建同名指令，先加可取消的「显示提醒」，再加一项核对过的极氪官方动作。找不到对应动作就跳过。
2. 回到本应用，核对车辆、名称和参数，点「保存关联，不运行」。旧关联按原名保留。取消关联不会删除系统指令。
3. 仅在车辆停妥且确认目标车辆后操作。每次从本应用发起都需确认，解锁另需机主验证。应用只能[按名称打开指令](https://support.apple.com/zh-cn/guide/shortcuts/apd624386f42/ios)，无法核验同名内容、当前选车或执行结果，请在极氪 App 或车旁复核。直接从 Siri 或系统快捷指令运行时，本应用的确认和验证不会生效。

</details>

## 隐私与使用边界

- 不经过作者服务器。Mac 的登录会话和密钥存放在本机钥匙串。云盘文件内的车况以密文保存，文件名、大小和修改时间仍可见。快照不含手机号、VIN、登录凭据或车辆位置。仅选取自己的专用文件夹，切勿共享。手机端断开不会停止 Mac，彻底停用见[暂停与解绑](Collector/README.md#暂停换码与解绑)。
- 「更多 → 备份与恢复」导出的 JSON **未加密**，可能含账单、停车备注、通勤时间和地点代号。自动车况、配对信息、原生月报、导入行程和座驾照片不随工具备份导出。旧手动模式可包含最近一条读数。勿将个人备份、配对码、验证码、账号、车牌或真实截图贴进 Issue。
- 月报截图在设备上识别。系统可能下载云端原件。高德搜站仅传固定关键词和来源等参数，不传车辆坐标。仓库与 IPA 供个人体验，不授予第三方商标或车辆外观的使用许可。
- 演示温区取自 [Open-Meteo](https://open-meteo.com/en/docs/historical-weather-api) 的上海市中心 ERA5 日均温，含经整理的 Copernicus Climate Change Service（C3S）再分析数据，按北京时间匹配并分档。天气数据按 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 署名，提供方未为本应用背书。
- Mac 端用到社区项目 [zeekr-ha-integration 的固定版本](https://github.com/DmytroVA/zeekr-ha-integration/tree/2f24d0acca96f6ed942f6542d291e03115316ac3/custom_components/zeekr_cloud/api)，保留[上游 MIT 许可](Collector/LICENSE.zeekr-ha-integration.txt)。

**验证范围**包括 iOS 与模拟器编译、合成数据测试和 Python 写入与 Swift 读取的互通检查。尚未完成真实账号、系统钥匙串授权、跨设备 iCloud 同步或各车型实车验证。
