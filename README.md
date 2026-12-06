<div align="center">

<img src="docs/logo.png" width="112" alt="每周一词条 logo">

# 每周一词条

**每周给自己装备一个成长词条，每天打卡记数据；周末由你决定：永久装备，还是本周结束。**

[![Release](https://img.shields.io/github/v/release/HenryHam88/weekly-perks?color=8FA68B&label=release)](https://github.com/HenryHam88/weekly-perks/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/HenryHam88/weekly-perks/total?color=A3B1BD)](https://github.com/HenryHam88/weekly-perks/releases)
[![License](https://img.shields.io/github/license/HenryHam88/weekly-perks?color=D9CBB4)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-Android-8FA68B)](#下载)
[![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white)](https://flutter.dev)

**简体中文**

</div>

每周一词条是一款开源的 Android 自我训练应用。像游戏里给角色装备「词条」一样，每周给自己装备一个——健康、专注、高精力、阅读、英语……——把它拆成每天可以打卡、可以计时、可以记数据的项目。一周结束时看数据结算，由你决定这个词条是**永久装备**（之后每周都带着），还是**本周结束**（回到词条库，以后再练）。

AI 每天根据你的词条和打卡数据推荐新词条；运动、睡眠、训练软件的成绩截图可以直接发给应用，自动识别成打卡数据。所有数据只保存在你自己的手机上。

## 截图

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/1_home.png" width="190"><br><sub>首页：本周词条</sub></td>
    <td align="center"><img src="docs/screenshots/2_home_permanent.png" width="190"><br><sub>永久装备</sub></td>
    <td align="center"><img src="docs/screenshots/3_timer.png" width="190"><br><sub>带着问题专注</sub></td>
    <td align="center"><img src="docs/screenshots/4_import.png" width="190"><br><sub>截图识别打卡</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/5_recs.png" width="190"><br><sub>AI 每日推荐</sub></td>
    <td align="center"><img src="docs/screenshots/6_energy.png" width="190"><br><sub>精力曲线</sub></td>
    <td align="center"><img src="docs/screenshots/7_settle.png" width="190"><br><sub>周日结算</sub></td>
    <td></td>
  </tr>
</table>

## 主要功能

**词条与项目**

- 词条全部是数据，不是写死的功能：预置 16 个模板（健康、专注、高精力、阅读、脑训练、计算、脑算力、聪慧游戏训练、金融模拟战、反应力、果断、顺序、安静、英语、体质、创造），可以改、可以删，也可以自己新建，或者写一句话让 AI 帮你填好。
- 每个词条由若干**项目**组成，六种类型：**打卡**（是/否）、**计时**、**数字**（带单位，可选求和 / 取最新 / 最大 / 最小）、**评分**（1–5）、**时刻**（几点睡、几点起，支持跨午夜）、**App 使用**（自动统计）。
- 设了「达标条件」的项目计入当天完成度；没设的只记录（比如体重）。当天完成度达到达标线（默认 80%）就算这天达标。

**每周节奏**

- 每周一个「本周词条」，加上所有「永久装备」的词条。中途安装、中途换词条，都只从开始那天算起。
- 周日 18:00 后可以结算：看每天的达标情况、每个项目的达标天数、计时统计，可选让 AI 写一段点评；然后决定「永久装备」或「本周结束」，顺手选好下周的词条。
- 忘了结算也没关系：下次打开会按顺序补结算，也可以「直接结束」。
- 日期条可以切到这周前几天补记；可以设一天的分界（比如凌晨 4 点前算前一天）。

**专注与精力**

- 计时型项目可以要求「带着问题专注」：开始前先写下这次要回答的问题和领域，结束时记下答案、标记解决 / 部分解决 / 没解决。没解决的问题下次计时可以一键接着攻。
- 「精力计时」：开始后，感觉精力下降就自己点停。记录页显示个人最佳、7 天平均、趋势和曲线，用来一点点拉长精力持续时间。
- 计时会在通知栏常驻；应用被系统杀掉也会恢复；忘了停超过 3 小时会提醒你改正。

**App 使用统计（只统计，不拦截）**

- 读取系统的「使用情况访问」数据，统计通讯、短视频、游戏等 App 的使用时长；可以把多个 App 建成一组（比如「短视频」= 抖音 + 快手 + B 站）。
- 接近 / 超过上限时发通知提醒；上限为 0 的项目一打开就提醒。不会阻止你打开任何 App。

**截图打卡**

- 在相册或任意 App 里「分享 → 每周一词条」，或者在应用里拍照 / 选图。
- 识图模型把截图里的数据对应到你当天的项目，单位换算由应用完成（比如「0.5h」→ 30 分钟）；然后出现**确认表**：每行可改、可取消；已有记录时可以覆盖 / 都保留 / 合并 / 跳过；没对上的数据可以记到已有项目、新建项目或忽略。
- 同一张图重复导入会提示；没有识图模型时照样可以手动填写，图片附在记录上。

**AI（可选）**

- 配置方式完全照搬 Proma（逐项对照见 [docs/proma对照清单.md](docs/proma对照清单.md)）：在「我的 → AI 模型 → 模型配置」添加渠道（Anthropic、Anthropic 兼容、OpenAI、DeepSeek、Kimi、智谱、火山引擎、MiniMax、通义千问、小米 MiMo，或任意 OpenAI Chat Completions 地址），每个渠道有启用开关、名称、请求地址（显示实际请求地址预览）、API Key、测试连接；模型可以「从供应商获取」，也可以「手动添加」任意模型 ID；每个模型能单独设置思考方式、标「能看图」。填第三方中转地址时会先确认一次。
- 两个功能各选「渠道 + 模型」：「整理词条与点评」「识图」，各自选思考档位。
- **联网搜索**和 Proma 一样：官方 DeepSeek 渠道用 DeepSeek 自带联网，通义千问（百炼）用百炼联网；其它模型由模型自己决定调用「搜索 / 读网页」，应用按「联网搜索」里排好的服务依次去搜（一个失败换下一个）。支持 11 种服务：DeepSeek 搜索（可填中转站地址和它自己的 Key）、博查、Tavily、Brave、Exa、Serper、Jina、Google 自定义搜索、SearXNG、自定义搜索接口、联网模型；每个都有「检测」。
- 请求失败的重试规则和 Proma 一样：只在还没收到任何回复时、且只对超时 / 限流 / 服务端错误 / 网络错误重试，一次最多发 5 次，累计等待不超过 30 秒；认证失败、余额不足、请求无效不重试。
- 「AI 模型」页底部有调用次数：今天各功能发了几次请求（每次重试、每次搜索都单独算）、最近 7 天合计。每个请求都设了输出上限。
- 每天早上（默认 7:00 后）自动推荐几个新词条，附推荐依据；可以先联网搜方法和研究，推荐卡片上会注明「已联网 / 未联网」并附来源。推荐不会自动生效，预览后点「加入词条库」才进你的库。
- 不配 AI 也能完整使用打卡、计时、统计和结算。

## 下载

从 [Releases](https://github.com/HenryHam88/weekly-perks/releases/latest) 下载最新版本。

| 安装包 | 适用设备 |
| --- | --- |
| `weekly-perks-<版本>-arm64-v8a.apk` | **绝大多数手机，推荐** |
| `weekly-perks-<版本>-armeabi-v7a.apk` | 较老的 32 位设备 |
| `weekly-perks-<版本>-x86_64.apk` | 模拟器、x86 平板 |
| `weekly-perks-<版本>-universal.apk` | 不确定选哪个时用这个（体积较大） |

需要 Android 7.0 及以上。第一次安装需允许「安装未知来源应用」。新版本可直接覆盖安装，数据会保留。

<details>
<summary>签名证书指纹</summary>

```
SHA-256: 38:80:CE:D9:28:5F:C9:5A:11:CF:91:C3:FF:C6:F2:C6:91:84:6E:82:45:18:1A:57:D9:EF:58:CA:C4:E9:E0:FF
```

用 `apksigner verify --print-certs <apk>` 核对。
</details>

## 快速开始

1. 安装打开，首页有三步引导：**选本周词条** → **配置 AI（可跳过）** → **授权使用情况（可跳过）**。
2. 在「词条库」里挑一个模板，比如「健康」，点「设为本周词条」。
3. 回到首页，点项目打卡、填数，或点 ▶ 开始计时。长按项目可以看当天的每条记录、改或删。
4. 周日晚上打开「结算」，决定永久装备还是本周结束，再选好下周的词条。

## 权限

| 权限 | 用途 | 不给会怎样 |
| --- | --- | --- |
| 通知 | 计时常驻通知、App 使用超时提醒、晚间打卡提醒、结算提醒 | 收不到提醒，其他功能正常 |
| 使用情况访问 | 统计 App 使用时长（只读，不拦截） | App 使用类项目不计入完成度 |
| 网络 | 调用你配置的 AI 服务商 | 不能用 AI |
| 开机启动 | 重启后恢复后台检查 | 重启后要先打开一次应用 |

在「我的 → 使用情况与 App 分组」里可以检查权限、打开电池优化设置、管理 App 分组。

## 隐私与数据

- 词条、打卡、计时、截图和使用统计只保存在本机，项目没有自己的服务器。
- 只有你主动使用 AI 功能时，相关内容才会发给你配置的服务商：每日推荐发送词条和近期打卡摘要；截图识别发送缩小后的图片和当天的项目清单；周点评发送这周的统计。
- API Key 存放在系统安全存储（Android Keystore）里。
- 「我的 → 备份与恢复」可以导出 / 导入一个 `.zip`（含数据和截图原图）。备份默认**不含** API Key，只有勾选「包含 API 密钥」时才写入；备份文件不加密，请勿外传。

## 常见问题

<details>
<summary>提醒不准时 / 后台统计不更新？</summary>

后台检查大约每 15 分钟跑一次，由系统调度。国产系统常会杀后台：请在「我的 → 使用情况与 App 分组」里点「打开电池优化设置」，把本应用设为「不限制」，并在系统设置里允许自启动。打开应用时也会立刻补一次。
</details>

<details>
<summary>App 使用时长和系统「数字健康」里的不一样？</summary>

应用按前台使用时间（从切到前台到离开）计算，系统各家的统计口径略有差别，几分钟内的差异是正常的。系统只保留最近几天的明细，应用会把每天的结果存在本地。
</details>

<details>
<summary>需要付费吗？</summary>

应用本身免费开源。AI 功能走你自己的 API Key，费用由对应服务商收取。每日推荐一天只自动跑一次（失败当天不再自动跑，只有「没连上网」时当天再试一次），可以在设置里关掉联网或关掉推荐；联网搜索服务（如博查、Tavily）按各自的价格收费。
</details>

<details>
<summary>识别出来的数据不对？</summary>

所有识别结果都要你在确认表里看过、勾选后才会保存，可以逐行修改。置信度低的行会标出来。识别质量取决于所选的识图模型。
</details>

**已知限制**

- 只有 Android 版，暂无同步，换手机用备份文件迁移。
- App 使用统计依赖系统的使用情况数据，部分系统可能被省电策略延迟。
- AI 推荐和识别的质量取决于所选模型。

## 从源码构建

需要 Flutter 3.50（stable）、Android SDK 和 JDK 17。

```bash
git clone https://github.com/HenryHam88/weekly-perks.git
cd weekly-perks
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi
```

没有签名配置时，release 包会用 debug 签名。要用自己的密钥签名，设置环境变量 `WEEKLY_PERKS_KEY_PROPERTIES` 指向一个 `key.properties`（`storeFile` / `storePassword` / `keyAlias` / `keyPassword`），或把它放在 `android/key.properties`（已在 `.gitignore` 中）。

README 截图由 `SCREENSHOTS=1 flutter test test/screenshots_test.dart --update-goldens` 生成（需要 Noto Sans SC 字体，路径用环境变量 `CJK_FONT` 指定）。

设计方案和「先当一周用户」的推演记录见 [docs/方案.md](docs/方案.md)。

## 反馈

有问题或建议请开 [Issue](https://github.com/HenryHam88/weekly-perks/issues)。更新记录在 [CHANGELOG.md](CHANGELOG.md)。

## 许可证

本项目基于 [MIT License](LICENSE) 开源。
