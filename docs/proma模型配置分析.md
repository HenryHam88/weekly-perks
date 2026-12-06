# Proma 模型配置分析（供 weekly-perks 完全照搬用）

> 审查后的决定（v0.1.2 已实现）：联网和重试完全按 Proma 做（工具循环、999 轮、Proma 的重试规则），§7 里「不做流式 / 不做工具循环 / 不重试」的初稿方案作废。实际实现与 Proma 的逐项对照见 [proma对照清单.md](proma对照清单.md)。

> 分析对象：`HenryHam88/proma-android`（本地克隆 `/workspace/proma-ref`，HEAD = `615c76c4 release: v0.19.58-android.11`），它移植自上游 `proma-ai/Proma`（上游仓库存在，但我没能按同样的目录结构读到源码，下面全部以安卓移植版源码为准）。
> 原则：只写代码里看得到的；推测的地方用「（推测）」标出。路径都相对 `/workspace/proma-ref`，缩写 `E=apps/electron/src`。
> 本文只是分析，没有改任何 weekly-perks 代码，也没有发版。

---

## 0. 一句话结论

1. **Proma 的「联网」和「模型」是两套完全独立的配置**。
   - 模型渠道（Channel）只管聊天用的模型。
   - 联网是单独的「搜索服务链」（`设置 → 联网搜索`）：DeepSeek 搜索 / 博查 / Tavily / Brave / Exa / Serper / Jina / Google / SearXNG / 自定义 HTTP / 联网模型，一个或多个，按顺序失败换下一个。
   - 模型是靠**客户端工具 `WebSearch` / `WebFetch`** 联网的：模型发起工具调用 → 应用执行搜索链 → 把结果回传给模型。
2. **weekly-perks 现在把「联网」做成了「给某个模型挂联网参数」**（照闪卡刷题 + 我自己加的各家方式），要求用户在联网槽里选一个「服务商 + 模型 ID」。这就是截图那个错的根源，而且不是 Proma 的做法。
3. **截图报错的根因**：我们把联网槽里的模型 ID `deepseek-search` 原样当聊天模型发给 `jiu联网` 的 `/chat/completions`，中转站回 400：只认 `deepseek-flash`、`deepseek-v4-pro`。
   `deepseek-search` 不是一个聊天模型，是用户为了让槽位能保存而填的名字（推测，见 §4.4）。
   在 Proma 里，这个中转站应该配成「DeepSeek 搜索」服务：填接口地址 + 它自己的 Key，**不需要任何模型 ID**，请求发到 `{地址}/tools/search`。
4. 建议：weekly-perks 的 AI 配置层**按 Proma 重写**（渠道 / 模型 / 思考声明 / 搜索服务链，各自一套），而不是继续在闪卡版上补丁。

---

## 1. 数据模型

### 1.1 渠道 Channel（模型供应商连接）

文件：`packages/shared/src/types/channel.ts`。存储：`~/.proma/channels.json`（`channel-manager.ts` 的 `readConfig`/`writeConfig`，原子写入 `writeJsonFileAtomic`）。

```ts
export interface ChannelModel {
  id: string          // 模型 ID（任意字符串，如 claude-sonnet-4-5-20250929）
  name: string        // 显示名称（手动添加时可空，空则等于 id）
  enabled: boolean    // 是否启用（只有启用的模型才出现在选择列表）
  source?: 'manual' | 'fetched'   // 手动添加的，拉取时保留
  thinking?: ModelThinkingConfig  // 思考声明与默认档位（缺省 = 自动识别）
}
export interface Channel {
  id: string; name: string        // 名称用户自定义
  provider: ProviderType          // 协议/供应商类型
  baseUrl: string
  apiKey: string                  // 加密后的 base64
  models: ChannelModel[]
  enabled: boolean                // 关闭后该渠道的模型不出现在选择列表
  createdAt: number; updatedAt: number
}
export interface ChannelsConfig { version: number; appliedPresetModelUpdates?: string[]; channels: Channel[] }
```

要点：
- **模型 ID 完全自由**：`ChannelModel.id` 就是一个字符串，手动添加、拉取都行；`name` 是显示名，相当于昵称。
- **「启用」是核心概念**：拉取回来的模型默认**未启用**（`ChannelForm.tsx` 的 `fetchAvailableModels` 合并逻辑），用户点选才启用；只有启用的模型能被选。
- **`source:'manual'`**：拉取模型时，手动加的永远保留（见 §2.3）。

### 1.2 供应商类型与默认地址

`ProviderType` 共 23 种（`channel.ts`）。新建时下拉里可选的（`ChannelForm.tsx:88 PROVIDER_OPTIONS`）：

| 类型 | 显示名 | 默认 Base URL | 协议（`packages/core/src/providers/index.ts` 注册表） |
|---|---|---|---|
| anthropic | Anthropic | `https://api.anthropic.com` | Anthropic messages |
| anthropic-compatible | Anthropic 兼容格式 | （空，填完整 `/v1/messages`） | Anthropic |
| openai | OpenAI | `https://api.openai.com/v1` | OpenAI Chat Completions |
| openai-responses | OpenAI Responses 格式 | `https://api.openai.com/v1` | Responses |
| openai-codex / github-copilot / xai | 订阅登录（OAuth） | （由 Pi SDK 管理，空） | Pi SDK |
| **deepseek** | DeepSeek | `https://api.deepseek.com/anthropic` | **Anthropic messages（不是 OpenAI 格式）** |
| google | Google | `https://generativelanguage.googleapis.com` | Gemini |
| kimi-api | Kimi API | `https://api.moonshot.cn/anthropic` | Anthropic |
| kimi-coding | Kimi Coding Plan | `https://api.kimi.com/coding/v1` | Anthropic（强制 UA） |
| zhipu | 智谱 AI | `https://open.bigmodel.cn/api/paas/v4` | OpenAI 兼容 |
| zhipu-coding / zhipu-coding-team | 智谱 Coding Plan（/团队版） | `https://open.bigmodel.cn/api/anthropic` | Anthropic |
| doubao-api | 火山引擎 API | `https://ark.cn-beijing.volces.com/api/v3` | OpenAI 兼容 |
| minimax | MiniMax | `https://api.minimaxi.com/anthropic` | Anthropic |
| qwen | 通义千问 | `https://dashscope.aliyuncs.com/compatible-mode/v1` | OpenAI 兼容 |
| qwen-token-plan | 通义千问 Token Plan | `https://token-plan.cn-beijing.maas.aliyuncs.com/apps/anthropic/v1/messages` | Anthropic |
| xiaomi / xiaomi-token-plan | 小米 MiMo | `https://api.xiaomimimo.com/anthropic` / `https://token-plan-cn.xiaomimimo.com/anthropic` | Anthropic |
| **custom** | OpenAI Chat Completions（自定义地址） | （空） | OpenAI 兼容 |

注意：**Proma 里没有「xAI API Key」和「OpenRouter」「硅基流动」「Ollama」预设**——xAI 只有订阅登录；其它三个要靠 `custom` 自己填地址。也就是说用户在 Proma 里接中转站，走的是 `custom`（或 `openai` / `deepseek` 改地址）（推测：用户的 `jiu联网` 属于其中之一，具体要看用户的 Proma 截图确认）。

预置模型（`channel-manager.ts:79-100`，首次创建渠道时灌入）：
- DeepSeek：`deepseek-v4-pro`、`deepseek-v4-flash`、`deepseek-flash`、`deepseek-v4-flash-vision-exp`
- Kimi：`kimi-k3`、`kimi-k2.6`
- 小米：`mimo-v2.6-pro`、`mimo-v2.6-flash`、`mimo-v2.6-pro-ultraspeed`（默认不启用）
- 通义 Token Plan：`qwen3.8-max-preview` 等 4 个
- 另有一次性「候选模型更新」`PRESET_MODEL_CANDIDATE_UPDATES`（带 id，记录在 `appliedPresetModelUpdates`，避免把用户删掉的模型又补回去）。
- 首次启动如果没有任何 DeepSeek 渠道，`listChannels()` 会自动创建一个预设 DeepSeek 渠道。

### 1.3 Key 存哪

- 渠道 `apiKey` 字段存 **加密后的 base64**：`encryptApiKey` → `safeStorage.encryptString`（桌面：Keychain/DPAPI；安卓移植：Keystore，`android/test/device-verify.mjs:103`「渠道密钥可解密（safeStorage ↔ Keystore）」）。加密不可用时退化成明文（代码里有 warn）。
- 列表接口返回的渠道 `apiKey` 保持加密；运行时 `decryptApiKey` / `resolveChannelRuntimeApiKey` 才解密。UI 编辑时 Key 输入框留空 = 不更新（`ChannelUpdateInput.apiKey` 空串表示不更新）。
- 订阅渠道（Codex/Copilot/xAI）把 OAuth 凭据 JSON 塞进同一个 `apiKey` 字段。（weekly-perks 用不到。）
- 搜索服务的 Key 另存于 `~/.proma/web-services.json`，同样 `safeStorage` 加密（`web-tools/config.ts` 的 `encryptSecret`）。

### 1.4 联网相关数据（`~/.proma/web-services.json`，`web-tools/config.ts`）

```ts
interface WebServicesFile {
  search: { provider; deepseekKey?; bochaKey?; tavilyKey?;   // 旧字段，保留不删
            services?: SearchServiceStored[] }                // android.10 起：有序的搜索服务链
  toggles: Record<string, boolean>   // 每个对话/会话的「联网」开关
  image: ImageConfigStored
}
// web-tools/search-services.ts
type SearchServiceKind = 'deepseek'|'bocha'|'tavily'|'brave'|'exa'|'serper'|'jina'|'google'|'searxng'|'custom'|'model'
interface SearchServiceStored {
  id; kind; name?; enabled; key?(加密); baseUrl?; cx?;
  engines?; categories?; custom?: CustomApiConfig;
  model?: { modelId: string; extraBody?: string /* JSON，合并进请求体 */ }
}
```

---

## 2. 设置界面与流程

### 2.1 屏幕

- `E/renderer/components/settings/ChannelSettings.tsx`：渠道列表（增、点进编辑）。
- `ChannelForm.tsx`（1531 行）：新建 / 编辑渠道表单，**编辑模式自动保存**（防抖 auto-save，toast「已保存」）；新建模式要点「创建」。
- `ModelThinkingEditor.tsx`：单个模型的「思考深度设置」。
- `WebSearchSettings.tsx`：联网搜索服务链。

### 2.2 渠道表单（`ChannelForm.tsx`）字段

1. 「基本信息」：供应商类型（下拉）、供应商名称、Base URL（`custom`/`anthropic-compatible` 标签叫「请求地址」，下面显示「预览：…」实际请求地址，`buildPreviewUrl`）、API Key（密码框 + 显示/隐藏）、「启用此配置」开关。
2. 「测试连接」按钮（直接用表单当前值，不用先保存）。
3. 「已启用模型」：每行 = 显示名（和 id）、思考摘要按钮（展开 `ModelThinkingEditor`）、取消启用 ✕。
4. 「可用模型」（折叠区，带「搜索可用模型…」）：点一行 = 启用；行尾删除；右上角「从供应商获取」。
5. 底部「手动添加」：`模型 ID（如 claude-opus-4-6）` + `显示名称（可选）` + 添加。`handleAddModel`：

```ts
const model: ChannelModel = { id: newModelId.trim(), name: newModelName.trim() || newModelId.trim(), enabled: true, source: 'manual' }
```

6. **第三方地址风险确认**：Base URL 和供应商默认值不同（`isThirdPartyBaseUrl`），失焦/拉取/测试/创建前弹「确认使用第三方中转站？」，确认一次后该地址不再问。

### 2.3 拉取模型的合并规则（`ChannelForm.tsx` `fetchAvailableModels`）

```ts
// 用成功拉取的结果作为权威清单替换：
// - source==='manual' 的模型一律保留（即便不在新结果里）
// - 在新结果里也存在的旧模型保留 enabled 状态
// - 新出现的模型默认未启用
// - 既不在新结果里、也不是手动添加的旧模型一律丢弃
// 拉取失败时保留现有列表
```

拉取接口（`channel-manager.ts fetchModels`）：
- OpenAI 兼容类：`GET {base}/models`（`resolveOpenAIModelsUrl`：如果 base 以 `/chat/completions` 或 `/responses` 结尾，会换成同级 `/models`），`Authorization: Bearer`，解析 `data[].id`，排序。超时 15 秒。
- DeepSeek：`GET {origin}/models`；Kimi：`{origin}/v1/models`；Anthropic 兼容和 Google 各有自己的端点。
- 失败不改本地列表，只显示错误消息。

### 2.4 测试连接（`channel-manager.ts testChannelDirect`）

- **OpenAI 兼容（openai / zhipu / doubao / qwen / custom）**：`GET {base}/models`，**不消耗任何 token**。
- DeepSeek / Kimi / 小米 / Token Plan：`POST /v1/messages`，`max_tokens: 8`，内容 `ping`，模型取「第一个已启用模型」，没有就用预设（`resolveDirectTestModelId`）。
- 结果分类（`channel-test-error.ts`）：以 HTTP 状态码为主：401 认证失败、402 额度不足、403 权限（含「API key」文字则按认证）、404 资源不存在（检查 Base URL 或模型）、408 超时、429 限流/额度、5xx 供应商异常、400 请求无效；只有 2xx 才算成功；错误详情脱敏（`Bearer …`、`sk-…`、`key=` 都替换成 `[REDACTED]`）并截断 500 字。

### 2.5 联网搜索设置（`WebSearchSettings.tsx`）

- 顶部说明：「在输入栏点地球图标后，模型可以搜索网页并读取网页内容。每个对话单独记住开关。」「自带联网的渠道」：官方 DeepSeek 渠道用自带联网，阿里百炼用百炼联网，都不需要下面的搜索服务；其它模型、Agent、子代理、科研模式用下面的搜索服务。
- 「搜索服务」：有序列表，每个服务有启用开关、上移/下移箭头、编辑、「添加」。
- 添加时选类型，各类型字段（`META`）：
  - **DeepSeek 搜索**：名称（可选）、**接口地址（可选，默认 `https://api.deepseek.com/v1`；用中转站时填它的地址，搜索和网页抓取都走这里）**、API Key（官方地址可留空复用官方 DeepSeek 渠道 Key；**中转站必须填它自己的 Key**，不会把官方 Key 发给第三方）。**没有模型字段。**
  - 博查 / Tavily / Brave / Exa / Serper / Jina：只有 Key。
  - Google 自定义搜索：Key + cx。SearXNG：站点地址 + 可选 Key，可「拉取」引擎与分类。
  - 自定义搜索接口：地址、GET/POST、查询词参数名、请求体模板（`{query}` `{count}` `{key}`）、Key 放哪（Bearer/请求头/查询参数/无）、额外请求头、结果 JSON 路径映射（`results`/`title`/`url`/`snippet`/`content`）。
  - **联网模型**：接口地址（到 `/v1` 为止）、API Key、**模型**（手填，或点「拉取」读 `/models` 后选）、**额外请求参数（JSON，可选，如 `{"enable_search": true}`）**。
- 「检测」：用 `Proma AI` 真搜一次（当前表单内容，无需先保存），显示条数、耗时、首条标题或失败原因；DeepSeek 类还会额外用 `https://example.com` 测一次网页抓取。

---

## 3. 请求是怎么构建的

### 3.1 协议适配器（`packages/core/src/providers/`）

每种协议一个 `ProviderAdapter`：`buildStreamRequest(input) → {url, headers, body}`，`parseSSELine`，`streamSSE`（`sse-reader.ts`）。**聊天一律流式（`stream:true`）**。

**OpenAI 兼容**（`openai-adapter.ts:196`）：

```ts
let bodyObj = { model: input.modelId, messages, stream: true }
bodyObj = applyChatThinking(bodyObj, resolveChatThinking(input, this.providerType))  // 思考字段
if (input.tools?.length) bodyObj.tools = toOpenAITools(input.tools)
// 供应商扩展字段（如阿里百炼 enable_search）；不覆盖已有字段
if (input.extraBody) for (const [k, v] of Object.entries(input.extraBody)) if (!(k in bodyObj)) bodyObj[k] = v
return { url, headers: { 'Authorization': `Bearer ${apiKey}`, 'content-type': 'application/json' }, body: JSON.stringify(bodyObj) }
```

- URL：`resolveOpenAIChatCompletionsUrl`（`url-utils.ts:174`）：以 `/chat/completions` 结尾就原样用，否则 `{base去尾斜杠}/chat/completions`（对用户从官网复制的地址有容错）。
- **没有 temperature，也没有 max_tokens**（聊天主请求）。标题生成才设（OpenAI 512、Anthropic 50）。
- 认证头只有 `Authorization: Bearer`。

**Anthropic 兼容**（`anthropic-adapter.ts:325`）：`POST {base}/v1/messages`，头里同时带 `x-api-key`、`Authorization: Bearer`、`anthropic-version: 2023-06-01`；`max_tokens` 基础 8192（MiniMax 2048），思考开启时按协议放大；`tools` = 客户端工具 + `serverTools`（服务端工具原样塞进去）。
- DeepSeek 在 Proma 里**默认走这条**（`'deepseek' → new AnthropicAdapter('deepseek')`），地址 `https://api.deepseek.com/anthropic`。

### 3.2 思考参数（数据驱动，`packages/shared/src/utils/thinking-control.ts`，1026 行）

- 档位：`off/minimal/low/medium/high/xhigh/max`，中文标签：关闭/最小/低/中/高/极高/最大。
- 每个模型的 `ThinkingControl` = `{kind: none|always|toggle|levels|budget, levels, defaultLevel, canDisable, encoding, effortMap, budgetMap}`。
- 优先级（文件头注释）：**模型编辑页的自定义声明（`ChannelModel.thinking`）> 已验证的 reasoning profile（DeepSeek V4 / OpenAI / Kimi K3 / GLM 5.x）> 内置规则表（Claude / Gemini / Qwen / 豆包 / 智谱 / Grok…）> 不支持**。
- 用户可在模型编辑页手动声明：`ModelThinkingConfig = { mode: auto|none|always|toggle|levels|budget, levels?, budgetMax?, defaultLevel?, defaultBudget?, encoding? }`，其中 `encoding`（请求格式）可手选：`openai-reasoning-effort`、`openai-responses-effort`、`anthropic-adaptive`、`anthropic-budget`、`deepseek-effort`、`gemini-level`、`gemini-budget`、`qwen-thinking`、`doubao-thinking`、`zai-thinking`、`generic-thinking`。
- 各编码写进请求体的字段（同文件注释）：OpenAI → `reasoning_effort`；通义 → `enable_thinking` + `thinking_budget`；豆包 → `thinking:{type}` + `reasoning_effort`；智谱 → `thinking:{type}`（GLM 5.x 另带 `reasoning_effort`）；DeepSeek（Anthropic 协议）→ `thinking:{type:enabled|disabled}` + `output_config.effort`，**关闭时显式发 `disabled`**；不支持思考的模型**不写任何字段**。
- 档位不被支持时：用户显式选 → 向下取最近档；继承的默认值 → 「关闭」在不能关的模型上回到模型默认档。

### 3.3 联网相关的请求体

见 §4。

---

## 4. 联网搜索：Proma 到底怎么做的

### 4.1 三条路径（`chat-service.ts:295-317`）

```ts
const webEnabled = isWebEnabled(conversationId)           // 每个对话自己的开关
const nativeWeb = webEnabled ? detectNativeWebSupport(channel) : null
if (webEnabled) {
  if (nativeWeb === 'deepseek')  { serverTools = DEEPSEEK_SERVER_TOOLS; ...加联网系统提示 }
  else if (nativeWeb === 'bailian') { extraBody = { enable_search: true }; tools += WebFetch }
  else if (modelLikelyLacksTools(modelId)) { 跳过，打 warn }
  else { tools = [...tools, ...CHAT_WEB_TOOLS]  // WebSearch + WebFetch 客户端工具
         systemPromptAppend += webSystemPrompt(hasSearchService()) }
}
```

`detectNativeWebSupport`（`web-tools/service.ts:20`）：

```ts
if (channel.provider === 'deepseek' && isOfficialDeepSeekUrl(channel.baseUrl)) return 'deepseek'   // 主机名以 deepseek.com 结尾
if (channel.provider === 'qwen' && /dashscope|aliyuncs\.com/.test(hostname)) return 'bailian'
return null
```

**所以：只有「官方 DeepSeek 地址」和「阿里百炼地址」是模型自带联网。其它任何渠道（包括所有中转站）都走第三条：客户端 WebSearch / WebFetch 工具 + 搜索服务链。**

### 4.2 路径一：官方 DeepSeek 服务端工具（`web-tools/deepseek-native.ts`）

```ts
export const DEEPSEEK_SERVER_TOOLS = [
  { type: 'deepseek_web_search', name: 'deepseek_web_search' },
  { type: 'deepseek_read_url',   name: 'deepseek_read_url' },
]
```

走 **Anthropic 协议**（`/anthropic/v1/messages`，流式），把这两个工具声明和客户端工具一起放进 `tools`；服务端块（`server_tool_use`、`web_search_tool_result`…）解析成界面上的搜索卡片，并**原样回传**给下一轮。

400 降级（`chat-service.ts:420-437`）：先去掉历史回传块重试一次，再不行就**改用客户端 WebSearch/WebFetch**（`fallBackToClientWebTools`）。

> 我另外查了 DeepSeek 官方文档（api-docs.deepseek.com/guides/web_tools）：同样的服务端工具也能用在 `POST /chat/completions`，写法 `tools:[{"type":"deepseek_web_search"},{"type":"deepseek_read_url"}]`，**文档要求用 `deepseek-flash` 模型**，不要设置指向这些工具的 `tool_choice`。weekly-perks 现在的 `WebMethod.deepseek` 就是这种写法，对官方 API 没问题；对中转站是否透传这些工具，未知。

### 4.3 路径三：客户端工具 + 搜索服务链（核心）

1. 工具定义（`web-tools/service.ts:85 CHAT_WEB_TOOLS`）：`WebSearch(query, count?)`、`WebFetch(url)`。系统提示追加 `<web_access>联网已开启（今天是 …）…`（`webSystemPrompt`）。
2. 模型发出 `WebSearch` 工具调用 → `chat-tool-executor.ts` → `runWebSearch` → `searchChain(resolveSearchChain(), query, count, …)`，把结果 JSON（`[{title,url,snippet,site?,date?,content?}]`）作为 tool 结果回传，模型继续回答（工具循环最多 `MAX_TOOL_ROUNDS = 999`，到上限再发一轮不带工具的最终请求）。
3. `resolveSearchChain`（`config.ts:151`）：按设置顺序，取**已启用且配置完整**的服务（`resolveService` 判定：deepseek 需有 key；model 需有 baseUrl + modelId；searxng 需有 baseUrl…）。
4. `searchChain`（`search-services.ts:331`）：按顺序试，失败 / 无结果换下一个；全部失败时抛一个带「每个服务失败原因」的错误，模型读得到，错误文案提示去「设置 → 联网搜索」检查；有服务正常响应但结果为空 → 按「无结果」返回。
5. `searchWithService`（`search-services.ts:248`）按 kind 分发：

| kind | 请求 |
|---|---|
| **deepseek** | `POST {normalizeDeepSeekBase(baseUrl)}/tools/search`，body `{query, count, need_content:false}`，头 `Authorization: Bearer {key}`；结果用 `summary` 作摘要。默认 base `https://api.deepseek.com/v1`；base 路径里没有 `/vN` 会补 `/v1`（`search-core.ts:34`）。与官方文档 `POST /v1/tools/search` 一致，官方对此接口**按成功请求计费 $0.75/千次**，不按 token。 |
| bocha / tavily / brave / exa / serper / jina / google / searxng | 各自的 HTTP 接口 |
| custom | 用户配置的 GET/POST + JSON 路径映射 |
| **model** | `POST {base去掉/chat/completions}/chat/completions`，body `{model: modelId, messages:[{role:'user', content: query}], stream:false, ...extraBody}`，**不带 tools**；`parseModelAnswer` 把回答当作一条「联网回答」结果，再从 `search_results`/`citations`/`search_info.search_results`/`annotations` 里提取来源链接 |

6. **Key 隔离**：`resolveDeepSeekServiceKey`（`search-core.ts:51`）——自己填了 Key 用自己的；没填且地址是官方才复用官方 DeepSeek 渠道的 Key；**中转站地址没填 Key 就是空（不会发官方 Key 给第三方）**。
7. WebFetch：本机直接抓网页（超时 20 秒、3MB、20000 字、拒绝本机/局域网）；失败或正文近空，且有启用的 DeepSeek 搜索服务时，改用 `POST {base}/tools/fetch`（可多个，按顺序）。

### 4.4 对「deepseek-search」这类名字的处理

- Proma **没有任何地方把 `deepseek-search` 当模型名**（全仓搜索只出现在 `bun.lock` 里的无关包）。
- Proma 里「DeepSeek 搜索」是服务种类 `kind:'deepseek'`，请求发到 `/tools/search`，**根本没有模型字段**。
- Proma 的「联网模型」(`kind:'model'`) 才有模型字段，但它**直接把用户填的 modelId 原样发给 `/chat/completions`**，不做改写。所以如果填 `deepseek-search`，中转站不认，Proma 也会得到同样的 400。
- 结论（推测）：用户在 Proma 里是用「DeepSeek 搜索」服务接 `jiu联网`（不需要模型名），到 weekly-perks 里因为联网槽强制选「模型」，就自己填了个 `deepseek-search`。这个推测需要用户确认他 Proma 里 `jiu联网` 的实际配置（是渠道、DeepSeek 搜索服务，还是联网模型）。

### 4.5 为什么 weekly-perks 用同样的配置失败，而 Proma 不会

用户在 weekly-perks 里的配置：服务商 `jiu联网` + 模型 `deepseek-search` + 方式「DeepSeek 联网工具」+ 模式「联网搜索」。我们代码（`lib/services/llm.dart` `body()` / `_post()`）发的是：

```
POST {jiu联网地址}/chat/completions
{ "model": "deepseek-search", "messages": [...], "tools":[{"type":"deepseek_web_search"},{"type":"deepseek_read_url"}], "thinking":{"type":"disabled"}, ... }
```

中转站的校验是按「模型名」来的，直接回 400：`The supported API model names are deepseek-flash, deepseek-v4-pro, but you passed deepseek-search.` 我们只是把这条 400 原样翻译成「服务商拒绝了请求(400)」。

深层原因是设计错了，不只是这一个字段：
1. **我们把「联网」做成「某个聊天模型 + 联网参数」**，因此必须有「模型 ID」。Proma 的联网是独立的搜索服务，DeepSeek 搜索服务不需要模型 ID。
2. 就算用户把模型改成 `deepseek-flash`，我们发的 `deepseek_web_search` 服务端工具能不能被中转站透传，**取决于中转站**，我们没有任何验证或降级（Proma 对官方 DeepSeek 也有 400 降级到客户端工具）。
3. 联网「测试」直接发聊天请求，每点一次就计一次调用，且失败时没有指引。用户截图里的「测试 4 次」就是在反复试这个配置；每次失败请求本身多半不计费，但计数器会涨（推测：该中转站对 400 不计费，未验证）。

Proma 对同一用户的配置的处理：`jiu联网` 地址 + Key 填进「DeepSeek 搜索」服务 → 搜索请求 `POST {地址}/v1/tools/search`（地址不带 `/v1` 会自动补）→ 检测按钮用 `Proma AI` 真搜一次并分别测抓取 → 之后模型通过 `WebSearch` 工具调用它。聊天用的模型渠道可以是完全另一个地方（官方 DeepSeek / 任意）。如果中转站其实没有 `/tools/search` 而是提供「联网模型」，则配成「联网模型」服务（填模型名 + 额外参数）。

---

## 5. 按功能选模型、默认值、兜底

- **Chat**：全局默认模型 `selectedModelAtom`（localStorage 键 `proma-selected-model`，值 `{channelId, modelId}`）+ **每个对话各自覆盖**（`useConversationModel`：对话里没选就用全局默认）。启动时校验：默认模型指向已删除的渠道就清掉（`renderer/main.tsx:221`）。
- **Agent**：`AppSettings.agentChannelId` / `agentModelId`（`E/types/settings.ts:303`）；启动时若渠道不存在或已关闭就清除。
- **子代理 / 科研**：各自存 `{channelId, modelId}`（`SubagentModelRef`、`ResearchModelRef`）。
- **标题生成**：用当前对话的渠道+模型（`generateTitle({userMessage, channelId, modelId})`），不另设模型。
- **后端校验**（`agent-model-selection.ts` `assertEnabledModelForChannel`）：渠道必须存在且启用、模型必须属于该渠道且已启用，否则抛错（不会悄悄换模型）。
- **选择器 UI**（`ModelSelector.tsx`）：弹层、按渠道分组、带搜索、选中打勾；只列已启用渠道的已启用模型；选模型旁有思考深度面板（`ThinkingDepthPanel`）。
- **没有「失败自动换模型」**。唯一的故障转移是**搜索服务链**（§4.3）。生图是另一套独立配置（`image-gen/`）。

---

## 6. 错误处理 / 重试 / token

- **聊天流重试**（`sse-reader.ts` `streamSSE`）：**仅在首字节前**、且只对 HTTP 408/425/429/5xx 或网络错误重试；最多 5 次，指数退避 1s/2s/4s/8s（±20%），累计等待预算 30 秒；其它 4xx（含 400/401/402）立刻抛出；200 流里的供应商错误不重试；用户取消不重试。
  - ⚠ 这与你对「省额度」的要求有冲突：429/5xx 通常不计费，但网络超时有可能已被服务端计费。移植时需要你决定要不要要这套重试（见 §7.5）。
- **工具循环**：`MAX_TOOL_ROUNDS = 999`（几乎不限）；到上限仍有工具结果就多发一轮不带工具的最终请求。
- **DeepSeek 服务端工具 400**：降级 → 去掉历史块重试一次 → 改客户端工具。
- **搜索链**：失败换下一个服务；每个服务单次请求（`SEARCH_TIMEOUT_MS = 20s`，联网模型 60s），**搜索服务内部不重试**。
- **错误文案**（`search-core.ts statusError`）：401/403 → 「{服务} 的 API Key 无效或没有权限（HTTP n）。请到「设置 → 联网搜索」检查 Key」；402 → 余额不足；429 → 请求过于频繁；400/422 → 「{服务} 拒绝了请求（HTTP n）：{响应前 200 字}」；其它 → 返回错误。网络错误区分离线（ENOTFOUND 等）/ 超时。
- **token / 用量**：我在聊天适配器和 SSE 读取里没有看到逐请求的 token 统计或每日调用计数；Chat 请求不设 `max_tokens`（Anthropic 协议是 8192 基础值）；标题生成有小上限（50 / 512）。Agent/科研侧有上下文用量（`context-usage.ts`）和科研 token 预算（`ResearchBudget`），与本需求无关。**所以「每日调用计数」是 weekly-perks 自己加的，保留。**

---

## 7. weekly-perks 移植方案（Flutter/Dart）

### 7.1 总体取舍

weekly-perks 的 AI 是**后台/单次任务**（每日推荐、识图、一句话生成、周点评），没有聊天界面。所以：
- **照搬**：数据模型、设置界面与交互、拉取/手动添加/启用、测试连接、思考声明、搜索服务链（含 DeepSeek 搜索 / 联网模型 / 自定义）、错误分类与脱敏、第三方地址提示。
- **不照搬**：流式 SSE、工具续接循环（见 7.4）、订阅登录（Codex/Copilot/xAI OAuth）、Agent/子代理/科研相关。

### 7.2 概念 → Dart 文件对照

| Proma | weekly-perks 新位置 | 说明 |
|---|---|---|
| `Channel` / `ChannelModel` / `ProviderType` / `PROVIDER_DEFAULT_URLS` / `PROVIDER_LABELS` | `lib/services/channels.dart`（替换 `providers.dart` 里的 `LlmProvider`/`ProviderPreset`） | 字段原样：`id,name,provider,baseUrl,enabled,models[{id,name,enabled,source,thinking}]`。Key 仍放 `flutter_secure_storage`（key 名 `channel_key_<id>`）。渠道 JSON 放 SharedPreferences（或 SQLite），带 `version` 和一次性迁移。 |
| 预置渠道/模型、`PRESET_MODEL_CANDIDATE_UPDATES` | `channels.dart` 内常量 | 先灌 DeepSeek/Kimi/智谱/通义/豆包/OpenAI/自定义 + Proma 的预置模型；一次性候选更新机制同样保留。 |
| URL 规范化 `url-utils.ts` | `lib/services/url_utils.dart` | 重点：`resolveChatCompletionsUrl`、`resolveModelsUrl`、`resolveMessagesUrl`、`normalizeBaseUrl`。 |
| 适配器（OpenAI / Anthropic） | `lib/services/llm.dart` 重写，拆成 `OpenAiAdapter`、`AnthropicAdapter`（**非流式**） | DeepSeek/Kimi/智谱 Coding/MiniMax/小米 的 Anthropic 协议各自头/地址规则照抄；OpenAI 兼容照抄 `Authorization: Bearer`。第一阶段至少做 OpenAI 兼容 + DeepSeek（两种协议择一，见 7.6 的建议）。 |
| 思考控制 `thinking-control.ts` + `ModelThinkingConfig` | `lib/services/thinking.dart`（取代 `providers.dart` 里的 `Reasoning`/`ReasoningSpec`） | 先移植档位枚举、`ThinkingControl`、`applyThinkingToBody` 里 OpenAI 兼容用得到的编码（openai-reasoning-effort、qwen、doubao、zai、generic、deepseek）；模型编辑页的手动声明（mode/levels/defaultLevel/encoding）同样做。 |
| 渠道设置页 `ChannelSettings` + `ChannelForm` | `lib/ui/channel_settings_page.dart`、`channel_form_page.dart`（取代 `llm_settings_page.dart` 的服务商部分） | 已启用模型 / 可用模型（带搜索）/ 手动添加（ID + 显示名）/ 从供应商获取 / 测试连接 / 启用开关 / 第三方地址确认；编辑模式自动保存。 |
| `fetchModels` 合并规则 | `channels.dart` `mergeFetched()` | 手动保留、保留 enabled、新模型默认未启用、陈旧的丢弃、失败不动。**配单测。** |
| `testChannelDirect` | `lib/services/conn_test.dart`（重写） | OpenAI 兼容：`GET /models`（0 token）；DeepSeek 等 Anthropic 类：`max_tokens: 8` 的 ping；错误分类 `classifyHttpStatus` + 脱敏 `SENSITIVE_PATTERNS` 照抄。 |
| 搜索服务链 `search-services.ts` / `search-core.ts` / `config.ts` | `lib/services/search/`：`search_core.dart`、`search_services.dart`、`search_config.dart` | `SearchServiceStored/Resolved`、`searchWithService`、`searchChain`、`testSearchService`、`parseModelAnswer`、`getPath`（JSON 路径）、`buildCustomRequest`、`normalizeDeepSeekBase`、`resolveDeepSeekServiceKey`。 |
| 联网设置页 `WebSearchSettings` | `lib/ui/web_search_settings_page.dart` | 服务链列表 + 开关 + 上下移 + 添加（选类型）+ 编辑 + 检测；DeepSeek 搜索的「接口地址（可选）/ Key」文案照搬。 |
| 每个对话的联网开关 `toggles` | **改为**每个功能一个开关：每日推荐「联网」开关（设置里） | weekly-perks 没有对话；用 `web_enabled_recs` 之类的布尔设置。 |
| 默认模型 / 校验 `assertEnabledModelForChannel` | `lib/services/settings.dart`：`ModelRef{channelId, modelId}`，三个槽：整理(general) / 识图(vision) /（联网改为见下） | 选择器只列已启用渠道的已启用模型；渠道/模型被删、被停用时清空并提示，不悄悄换。 |

### 7.3 要替换 / 删除的现有代码

- **删除**联网槽里的「选服务商 + 模型 + 联网方式 + 模式」整套（`llm_settings_page.dart` 的 `_webGroup`、`web_search.dart` 里的 `WebMethod`/`resolveWebMethod`/`webProblem`、`settings.dart` 的 `webConfig`、`llm.dart` 里按方式分支的 `body()`、`_chatXai`、`_chatKimi`）。这些是我加的，不是 Proma 的做法，也是这次问题的来源。
  - xAI/Kimi/通义/智谱/OpenRouter 的「模型自带联网」**不丢**：它们在 Proma 里的对应物是搜索服务里的「联网模型」类型（填地址 + Key + 模型 + 额外参数 JSON，例如 `{"enable_search": true}`），保留这个做法。
- **保留**：每日调用计数器、`max_tokens` 上限、daily-rec 的原子锁（`checks.dart`）、不自动重试（见 7.5）。
- `ai.dart` 的每日推荐流程要改（见 7.4）。

### 7.4 联网在每日推荐里怎么用（核心设计）

Proma 的做法是「模型调用 WebSearch 工具」。weekly-perks 有两种移植方式，**请你选一种**：

- **方案 A（建议）：应用代码直接调搜索链，模型不参与决定搜什么。**
  1. 一次很小的聊天请求（`max_tokens≈300`），让通用模型根据用户数据产出 ≤3 个搜索词（每个 ≤128 字符）。
  2. 用搜索服务链搜这 3 个词（DeepSeek 搜索不耗 token，按次 $0.75/千次；失败换下一个服务；这一步不涉及任何模型请求）。
  3. 把结果摘要放进第二次聊天请求，让模型整理成推荐词条（沿用现在的 JSON 约束）。
  - 总共固定 **2 次模型请求 + ≤3 次搜索请求**，额度完全可预期，且不需要模型支持函数调用。
  - 缺点：不是 Proma 逐字的「模型自己决定搜什么」。
- **方案 B：完全照 Proma：给模型 `WebSearch`/`WebFetch` 函数工具，做工具续接循环。** 每一轮都是一次模型请求，轮数我会封顶（比如 3 轮）；要求所选模型支持函数调用（Proma 用 `modelLikelyLacksTools` 粗判）。
  - 更贴近 Proma，但每日额度不可预期，适合以后需要「对话式」时再做。

官方 DeepSeek 渠道（地址 `*.deepseek.com`）可以额外保留「模型自带联网」路径（`detectNativeWebSupport` = deepseek / bailian）：用 `deepseek-flash` 走 `/chat/completions` + `deepseek_web_search`（官方文档写法），这是 Proma 也有的路径，且 DeepSeek 对服务端联网**只按 token 计费、不另收搜索费**。400 时降级到上面的搜索链（照搬 `fallBackToClientWebTools` 的思路）。

### 7.5 额度与重试（和你上次的要求的对照）

- Proma：首字节前对 408/425/429/5xx/网络错误最多重试 5 次、30 秒预算。
- 你上次明确要「不浪费额度」。建议：**默认不重试**（保持 v0.1.1 的行为）；如果你想要 Proma 的行为，可以只对 429/5xx 和「连接失败」重试，且限制 ≤1 次、≤8 秒、后台任务才用。这个需要你拍板。
- 每日推荐的原子占位 + 失败当天不重试 + 调用计数器保留。
- 「测试连接」改成 Proma 的方式：OpenAI 兼容用 `GET /models`（0 token）；只有 Anthropic 协议类才发 `max_tokens: 8` 的 ping。联网「检测」= 一次搜索（DeepSeek 搜索不耗 token）。

### 7.6 让用户的 `jiu联网` + DeepSeek 配置真正可用

1. 设置里有两处各自独立：
   - **模型渠道**：照 Proma 添加渠道，类型选 DeepSeek / 自定义，地址和 Key 按用户 Proma 里的同一份填。聊天用的 `deepseek-flash` / `deepseek-v4-pro` 手动添加或拉取后启用（该中转站 400 报文本身就列出了它支持的模型名）。
   - **联网搜索**：添加「DeepSeek 搜索」服务，接口地址填 `jiu联网` 的地址（我们会自动补 `/v1`），Key 填它自己的，点「检测」→ 看搜索 + 抓取是否都通过。如果它其实提供的是联网**模型**，就改添「联网模型」服务，填模型名和额外参数。
2. 推荐流程用方案 A；用户在每日推荐设置里勾选「联网」即可，不需要在联网槽里再选「模型」。
3. 协议选择的建议：**默认用 OpenAI 兼容（`/chat/completions`）去对接 DeepSeek 及其中转站**（官方 DeepSeek 文档也支持，且 `GET /models` 做测试 0 token），**不先实现 Anthropic 协议**；Proma 的 DeepSeek 默认走 `/anthropic`，这是因为它的 Agent/思考块续接需要，weekly-perks 不需要（这是推测，Proma 源码没有明说理由）。如果你要求「完全一致」，可以第二阶段补 `AnthropicAdapter`，渠道类型加上 `deepseek(anthropic)`，两者并存。
4. **必须向用户确认的一点**：他 Proma 里 `jiu联网` 现在是哪种配置（渠道？DeepSeek 搜索服务？联网模型？），并且那个中转站的 `/v1/tools/search` 是否可用。我无法从代码判断这个中转站的实际能力。

### 7.7 闪卡刷题 vs Proma 的差异与建议

| 项 | ai-flashcards | Proma | 建议 |
|---|---|---|---|
| 配置结构 | 供应商(预设+自定义) + 模型 ID 列表 + 每个功能选「服务商+模型」 | 渠道 + 模型(启用开关/来源/思考声明) + 搜索服务链分离 | 以 Proma 为准；保留闪卡的「每个功能单独选模型」UI |
| 模型启用 | 无（都可选） | 每个模型启用/停用 | 照 Proma；选择器只列已启用 |
| 手动添加 | ID + 昵称 | ID + 显示名，`source:'manual'` 拉取时保留 | 照 Proma（我们现有逻辑在拉取时会丢手动？需要用测试确认） |
| 联网 | 在聊天请求里挂 DeepSeek 服务端工具（只支持 flash） | 独立搜索服务链 + 客户端工具；官方 DeepSeek/百炼才用自带联网 | 以 Proma 为准（本次失败的根因） |
| 测试连接 | 发一次小聊天 | OpenAI 兼容用 `GET /models`；Anthropic 类 8 token ping | 照 Proma（更省额度） |
| 思考 | 内置 `Reasoning` 表 | 数据驱动 + 模型级手动声明 + 可选请求格式 | 照 Proma |
| 重试 | 有（我们当时已去掉） | 首字节前最多 5 次 | 见 7.5，由你决定 |
| 调用计数 | 无 | 无 | weekly-perks 自己保留 |
| 密钥 | secure storage | safeStorage 加密 | 同 |

### 7.8 分阶段计划（验收时每阶段都给你看）

1. **阶段 1：渠道与模型**——`channels.dart`、URL 工具、渠道设置页、拉取合并/手动添加/启用、测试连接（`GET /models`）、选择器；迁移现有 v0.1.1 的服务商配置；单测：持久化、合并规则、URL 规范化、迁移。
2. **阶段 2：搜索服务链**——DeepSeek 搜索（官方/中转）、联网模型、自定义接口、博查/Tavily 等；设置页 + 检测；单测：请求体/路径、Key 隔离、`searchChain` 失败切换、`parseModelAnswer`。
3. **阶段 3：接入每日推荐**——方案 A；联网开关；官方 DeepSeek 的自带联网 + 400 降级；保留原子锁/计数器/max_tokens。
4. **阶段 4（可选）**：思考声明的手动编辑、Anthropic 适配器、更多搜索服务。

每个阶段都用 mock 的 HTTP 单测验证请求形状；**真实接口（尤其 `jiu联网`）我没有密钥，无法在这边联网验证**，需要你在手机上用「检测」按钮确认，并把检测结果截图给我。

---

## 附：这次分析读过的主要文件

- `packages/shared/src/types/channel.ts`
- `apps/electron/src/main/lib/channel-manager.ts`
- `apps/electron/src/main/lib/channel-test-error.ts`
- `apps/electron/src/main/lib/chat-service.ts`
- `apps/electron/src/main/lib/chat-tool-executor.ts`
- `apps/electron/src/main/lib/agent-model-selection.ts`
- `apps/electron/src/main/lib/web-tools/{config,deepseek-native,search-core,search-services,service}.ts`
- `apps/electron/src/renderer/components/settings/{ChannelForm,WebSearchSettings}.tsx`
- `apps/electron/src/renderer/components/chat/ModelSelector.tsx`
- `apps/electron/src/renderer/atoms/chat-atoms.ts`
- `apps/electron/src/renderer/hooks/useConversationSettings.ts`
- `packages/core/src/providers/{index,openai-adapter,anthropic-adapter,sse-reader,url-utils,thinking-request}.ts`
- `packages/shared/src/utils/thinking-control.ts`（只读了头部和 `ModelThinkingConfig`，1026 行里的各家具体规则表没有逐条核对）
- `PROGRESS.md`
- DeepSeek 官方文档：`api-docs.deepseek.com/guides/search/`、`/guides/web_tools/`、`/api/search/`（用来核对 `/v1/tools/search` 和服务端联网工具）

## 附：没验证的点

- 用户 Proma 里 `jiu联网` 的真实配置类型；该中转站是否实现 `/v1/tools/search`、`/v1/tools/fetch`、`deepseek_web_search` 透传——代码里看不到，需要用户确认或用 Proma 的「检测」结果判断。
- Proma 各模型家族的思考规则表细节（`thinking-control.ts` 后半、`reasoning-profile.ts`）。
- 上游 `proma-ai/Proma` 的源码布局与安卓移植版是否完全一致（安卓版的「搜索服务链」是 android.10 新增，`PROGRESS.md` 里有记录）。
