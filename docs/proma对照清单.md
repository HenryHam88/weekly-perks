# Proma 模型配置 ↔ 每周一词条 v0.1.2 对照清单

对照对象：Proma 源码（`ChannelForm.tsx`、`ChannelSettings.tsx`、`ModelThinkingEditor.tsx`、`WebSearchSettings.tsx`、`main/lib/web-tools/*`、`packages/core/src/providers/*`、`thinking-control.ts`、`sse-reader.ts`）。
分析过程见 [proma模型配置分析.md](proma模型配置分析.md)。分析文档 §7 里「不做流式 / 不做工具循环 / 不重试」的初稿方案已被审查后的决定取代：**联网和重试都完全按 Proma 做**。

标记：✅ 照搬 · 🔧 有改动（附原因） · ➕ 本 App 自己加的 · ⛔ 不做（附原因）

对应代码：`lib/services/ai/`（channels / thinking / chat / chat_runner / channel_test / search / migrate_v011）、`lib/services/settings.dart`、`lib/ui/ai_settings_page.dart`、`lib/ui/ai/`。

## 1. 渠道（模型供应商连接）

| Proma | 本 App | 状态 |
|---|---|---|
| Channel 数据：id、name、provider、baseUrl、models、enabled、createdAt/updatedAt | 同结构，存 SharedPreferences `channels`（`{version, appliedPresetModelUpdates, channels}`） | ✅ |
| Key 加密存储（safeStorage） | flutter_secure_storage，键 `channel_key_<id>`；界面不回显，「留空则不更新」 | ✅ |
| 供应商：anthropic、anthropic-compatible、openai、deepseek、kimi-api、kimi-coding、zhipu、zhipu-coding、doubao-api、minimax、qwen、qwen-token-plan、xiaomi、xiaomi-token-plan、custom | 同一组，默认地址、名称、说明文案一致 | ✅ |
| OAuth 订阅登录（Codex、Copilot、xAI） | — | ⛔ 需要桌面浏览器登录流程和 Proma 的服务端，手机 App 做不了 |
| openai-responses、google 原生协议 | 不在下拉里（旧数据里出现时仍可显示名称） | ⛔ 两种协议的适配器体量大、手机端用不上；Google 可用 OpenAI 兼容地址走 custom |
| zhipu-coding-team | — | ⛔ 团队版要 Proma 账号体系 |
| qwen-anthropic（隐藏的兼容类型） | 保留定义与默认地址，不在下拉里 | ✅（与 Proma 一样隐藏） |
| 首次启动自动建一个 DeepSeek 渠道（预设模型） | 自动建「DeepSeek」渠道（未启用，等你填 Key） | ✅ |
| 预设模型增量更新（`appliedPresetModelUpdates`） | 同样按版本只应用一次 | ✅ |
| 渠道列表：显示供应商、已启用模型数、启用开关、编辑、删除确认 | 同（「确定删除渠道「X」？此操作不可恢复。」） | ✅ |
| 删除渠道时清掉用到它的功能模型 | 同，另外删掉它的 Key | ✅ |

## 2. 渠道表单（ChannelForm）

| Proma | 本 App | 状态 |
|---|---|---|
| 基本信息：供应商类型、名称、Base URL / 请求地址、「预览：…」实际请求地址、API Key（显示/隐藏）、启用此配置 | 同 | ✅ |
| 切换供应商时换默认地址和预设模型 | 同（`providerChangePresetModels`） | ✅ |
| 测试连接（用表单当前值，不用先保存）：OpenAI 兼容类 `GET /models` 不花 token；Anthropic 类 `POST /v1/messages max_tokens 8` | 同 | ✅ |
| 测试结果按状态码分类（401/402/403/404/408/429/5xx/400），错误详情脱敏、截断 500 字 | 同 | ✅ |
| 已启用模型：显示名、思考摘要按钮（展开思考编辑器）、✕ 取消启用 | 同 | ✅ |
| 可用模型：点一行启用、行尾删除、多于 5 个时显示搜索框、「未找到匹配的模型」「所有模型已启用」 | 同 | ✅ |
| 从供应商获取：成功时用结果替换；manual 模型保留；还在的旧模型保留启用状态；新模型默认不启用；其它丢弃；失败不动列表 | 同 | ✅ |
| 拉取地址：OpenAI 兼容 `{base}/models`（以 `/chat/completions` 或 `/responses` 结尾的换成同级 `/models`）、DeepSeek `{origin}/models`、Kimi `{origin}/v1/models`、Anthropic 兼容端点，15 秒超时 | 同 | ✅ |
| 手动添加：模型 ID + 显示名称（可选），`source: 'manual'` | 同 | ✅ |
| 编辑模式防抖自动保存 +「已保存」提示；新建模式点「创建」 | 同（600 ms 防抖，返回时立即保存；新建时退出会问「放弃未保存的更改？」） | ✅ |
| 第三方地址风险确认（失焦、拉取、测试、创建前），确认过的地址不再问 | 同 | 🔧 对话框里 Proma 说「Proma 仅作为本地 Agent…」那段换成了本 App 的说明（Key 只发给你填的地址，应用没有服务器）；其余文字照搬 |
| 必须填 Key（`hasRequiredSecret`） | 同，所有供应商都要求（包括 custom） | ✅ |
| — | 已启用模型上多一个「能看图」开关 | ➕ 识图功能要知道哪个模型能看图；Proma 靠模型能力表，本 App 允许手动标 |

## 3. 思考（thinking）声明

| Proma | 本 App | 状态 |
|---|---|---|
| `thinking-control.ts`：按供应商 / 模型 id 推断思考能力（模式、档位、预算、编码方式），请求体按协议生成思考字段 | 整体移植到 `thinking.dart`（推断表、`resolveChatThinking`、`applyChatThinking`、Anthropic `max_tokens` 放大） | ✅ |
| ModelThinkingEditor：控制方式、档位、Token 预算、编码方式、默认档位（跟随全局） | 同 | ✅ |
| 编辑器里的「检测」按钮（真发请求探测模型支持哪种思考） | — | ⛔ 每次探测都要花钱，而且结果只是辅助；推断表加手动声明已够用 |
| ThinkingDefaultsSettings（全局默认思考深度） | 每个功能（整理词条与点评、识图）各选一个思考档位；没选时用模型声明的默认档位，再没有就关闭 | 🔧 本 App 没有对话框，按功能选比全局默认更直接 |

## 4. 按功能选模型

| Proma | 本 App | 状态 |
|---|---|---|
| 对话 / Agent / 子代理 / 科研各存 `{channelId, modelId}` | 「整理词条与点评」「识图」各存 `{channelId, modelId}` | ✅（功能不同，机制一样） |
| 渠道必须存在且启用、模型必须已启用，否则报错，不会悄悄换模型 | 同（「渠道「X」未启用」「…还没有填写 API Key」等提示） | ✅ |
| 选择器按渠道分组，只列已启用渠道的已启用模型，带搜索框 | 底部弹层，按渠道分组，只列已启用的；识图只列「能看图」的模型 | 🔧 没有搜索框：手机上模型数通常很少 |
| 没有失败自动换模型 | 同 | ✅ |

## 5. 联网

| Proma | 本 App | 状态 |
|---|---|---|
| 三条路径：官方 DeepSeek 渠道 → 服务端联网工具；阿里百炼 → `enable_search`；其它 → 客户端工具 + 搜索服务链 | 同（只有官方 DeepSeek 和百炼用自带联网） | ✅ |
| DeepSeek 服务端工具返回 400 → 去掉历史块重试一次 → 改客户端工具 | 同 | ✅ |
| 客户端工具：模型自己调 WebSearch / WebFetch，App 执行；`MAX_TOOL_ROUNDS = 999`；到上限再发一轮不带工具的最终请求 | 同 | ✅ |
| 联网开关：输入栏地球图标，每个对话单独记 | 「每日推荐时联网」开关（默认开） | 🔧 本 App 只有每日推荐需要联网 |
| 搜索服务链：有序、启用开关、上移/下移、失败换下一个、服务内部不重试 | 同 | ✅ |
| 11 种服务：DeepSeek 搜索、博查、Tavily、Brave、Exa、Serper、Jina、Google 自定义搜索、SearXNG、自定义搜索接口、联网模型 | 同，字段和说明文字照搬 | ✅ |
| DeepSeek 搜索：接口地址可选（默认 `https://api.deepseek.com/v1`），`POST {base}/v1/tools/search`；官方地址可复用官方 DeepSeek 渠道的 Key，中转站必须填自己的 Key | 同。**你的「jiu联网」就是一个 DeepSeek 搜索服务**：填 jiu 的地址和 jiu 的 Key | ✅ |
| SearXNG「拉取」引擎与分类；联网模型「拉取」模型、额外请求参数（JSON） | 同（还有 Perplexity / 通义两个一键填参数按钮） | ✅ |
| 自定义接口：GET/POST、参数名、请求体模板、Key 位置、额外请求头、结果路径映射 | 同 | ✅ |
| 「检测」：用当前表单内容搜「Proma AI」，显示条数、耗时、首条标题或失败原因；DeepSeek 类再用 `https://example.com` 测网页读取 | 同（检测词也是「Proma AI」） | ✅ |
| 搜索超时 20 秒（联网模型 60 秒）；错误文案（401/403/402/429/400/422、离线/超时） | 同 | ✅ |
| WebFetch：HTML 转文本，按 charset 解码（含 GBK） | HTML 转文本、长度和体积上限一样；只按 UTF-8 解码 | 🔧 Dart 没有内置 GBK 解码，GBK 网页可能乱码 |
| 请求的 User-Agent 写 Proma | 写本 App 自己的 | 🔧 不冒充 Proma |
| 系统提示里的「今天日期」 | 用手机本地日期 | 🔧 与「每天」的分界一致 |

## 6. 请求、流式与重试

| Proma | 本 App | 状态 |
|---|---|---|
| 一律流式 SSE；OpenAI 兼容 `Authorization: Bearer`，地址补 `/chat/completions`；Anthropic 兼容 `POST /v1/messages`，带 `x-api-key` + Bearer + `anthropic-version` | 同 | ✅ |
| `extraBody` 不覆盖已有字段 | 同 | ✅ |
| 重试只在首字节之前，只对 408/425/429/5xx 和网络错误 | 同 | ✅ |
| 退避 1/2/4/8 秒、±20% 抖动、单次最多 8 秒、总等待 ≤30 秒 | 同 | ✅ |
| 收到任何事件后不再重试；200 流里的供应商错误（ProviderStreamError）不重试；首字节超时 30 秒 | 同 | ✅ |
| 注释写「最多重试」若干次，**代码实际最多发 5 次** | 按代码做：**一次请求最多发 5 次** | ✅（按实际代码） |
| Chat 不设 `max_tokens`（Anthropic 基础 8192，MiniMax 2048） | 每个功能有上限：联网 4000、每日推荐 6000、AI 帮我填 4000、周点评 1200、识图 2500（Anthropic 协议用它代替 8192，思考开启时照样放大） | ➕ 省额度 |
| 没有调用计数 | 「AI 模型」页显示今天各功能和最近 7 天的调用次数；**每次 HTTP 尝试（含重试）记 1 次**，每次搜索 / 网页读取也记 1 次 | ➕ |
| — | 每日推荐用数据库一行记录原子占位：前台、后台不会重复跑；失败当天不再自动跑（只有「没连上网」时当天再试一次） | ➕ 保留 v0.1.1 的保护。最坏情况：断网时一天 2 次运行 × 每次 5 次尝试 = 10 次请求，都发不出去，不花钱 |

## 7. 从 v0.1.1 迁移

| 项 | 做法 |
|---|---|
| 服务商、Key、模型、昵称、「能看图」 | 原样搬成渠道（id 不变）；DeepSeek 官方 → `deepseek`（Anthropic 地址）；Kimi 官方 → `kimi-api`；通义 → `qwen`；智谱 → `zhipu`；豆包 → `doubao-api`；其它地址 → custom（补成完整的 `…/chat/completions`） |
| 功能模型 | 「整理词条与点评」「识图」原样保留；思考档位从旧的按模型设置带过来 |
| 旧的「联网搜索」模型 | 看起来是 DeepSeek（方式、服务商、地址或模型名里有 deepseek）→ 变成一个「DeepSeek 搜索」服务排在最前面；中转站地址连同它的 Key 一起带过去。其它（如 Grok、通义、OpenRouter）→ 丢弃，首页和「AI 模型」页提示一次「AI 设置已升级」 |
| 备份 | 新旧格式的备份都能导入（旧格式导入时再迁移一次） |

## 8. 没有测试到的

- 没有真机：只在测试环境里跑过界面冒烟测试，没在手机上点过。
- 没有调用真实接口：所有请求都用模拟 HTTP 测的（含重试、工具循环、DeepSeek 400 降级、搜索链）。**jiu联网没有真连过**，第一次用请先在「联网搜索」里点「检测」。
