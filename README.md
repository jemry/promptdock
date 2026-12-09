# PromptDock

macOS 纯 Swift 单进程菜单栏效率中心，融合**提示词管理、终端命令引擎、凭据速拷、全局划词动作**与**五页签原生管理后台**。

在任何应用里按 **⌥Space** 智能分流：选中文字时直进划词动作面板（翻译 / 解释 / 改写 / 报错排查 / 复制原文 / 存入 Obsidian）；无选区时进入统一检索面板（提示词 + 终端命令 + 服务器凭据混排）。按 **⌥C** 直达终端命令分组。

<p align="center"><img src="docs/screenshots/command-panel.png" width="760" alt="终端命令与统一检索面板：左侧模糊与拼音检索，右侧参数填空与终端防误触预览"></p>

<p align="center"><img src="docs/screenshots/action-panel.png" width="760" alt="全局划词动作面板：含大模型处理与免模型本地复制/直落笔记"></p>

---

## 核心特性

### 1. 终端命令引擎与凭据速拷（`⌥C`）
- **多源自动装配**：自动扫描 `~/.zshrc`（自动跳过 `export` 与敏感赋值行）、`~/scripts`、`~/.local/bin`，并与自定义命令库 `commands.yaml` 合并去重。
- **参数填空与口语检索**：支持 `<port>` 等交互式占位参数实时填空；支持中文拼音/首字母（`ckdk` → 查看端口）与 `overrides` 口语同义词覆盖层，按使用频次（Frecency）自动置顶。
- **终端宿主防误触**：识别 Ghostty / iTerm2 / Terminal / Warp / Rex 等终端宿主，按下 `↩` 仅将命令剥离首尾换行后**填上命令行，绝不自动敲回车执行**；非终端软件默认复制，`⇧↩` 强制送终端。
- **AI 生成命令与拆解（`⌘K` / `⌘E`）**：面板内直接自然语言生成候选命令（支持去重沉淀入 `commands.yaml`）或对单条命令逐参数解释；**带敏感标记条目硬拦截，禁止发往任何大模型**。
- **Paste 收藏看板只读同步**：直接只读解析本机 Paste SQLite（含 Schema 版本探测防静默读空），与 `~/.secrets/promptdock-pinboards.json`（强制 `0600`）合并，自动提取 IP / `IP:Port` / 域名 / SSH 速拷胶囊。

### 2. 全局划词动作与免模型本地直出（`⌥Space` / `⌥⇧Space`）
- **大模型流式动作**：翻译、概念解释、润色改写、报错排查、要点总结、一句话建系统日程/待办（`output: schedule`）；流式输出支持朗读（短英文自动标 IPA 音标）、一键替换原文、复制或返回重跑。
- **免模型本地动作（0ms 零消耗）**：
  - `output: copy_raw`（**复制原文**）：跨浏览器与任意软件选中内容后，不调用模型直接写入剪贴板并收起面板。
  - `output: obsidian_clip`（**直接收藏到笔记**）：不调用模型，将选区原文连同来源应用直接归档进 Obsidian 剪藏目录。
- **Obsidian 双归档**：AI 结果页底部提供 **「📑 存入笔记」**（默认写入活跃 Obsidian 库的 `剪藏/划词收集/`）与 **「⭐ 收藏词汇」**（自动提炼去重写入 `词汇表/`），支持不拆分 / 按月 / 按天滚动。

### 3. 提示词管理与零延迟交互
- **快速查找与占位符**：模糊搜索标题、关键词、标签和内容；提示词中写 `{{天数}}` 粘贴后光标自动选中等待输入。
- **浅色毛玻璃零延迟规范**：基于 `@Observable` 细粒度状态与列表数据预计算，切换/滚轮/键控全程零主线程卡顿。

---

## 快捷键一览

| 快捷键 | 功能 |
|---|---|
| `⌥Space` | 智能分流：有选区进划词动作面板；无选区进统一检索（可在设置中关闭智能分流） |
| `⌥C` | 直达终端命令分组（`⇥` 切换域，`[` / `]` 切换子分类） |
| `⌥⇧Space` | 强制打开划词动作面板 |
| `⌘K` | 面板内切入 AI 自然语言生成命令 |
| `⌘E` | 解释当前选中命令的参数与风险（敏感条目拦截） |
| `⌘C` / `↩` / `⇧↩` | 复制 / 智能上屏（终端填行不执行）/ 强制送入终端 |
| `⌘,` | 打开五页签原生管理中心 |

---

## 五页签原生管理中心（`⌘,`）

全部配置可视化维护，修改后 `⌘S` 原子写入纯文本并保留 `.bak` 备份，无需手改文件：

1. **通用与存储**：全局快捷键、智能分流开关、终端宿主防误触、四层本机存储路径（可自由迁移配置目录至任意文件夹）、Obsidian 笔记归档与词汇表路由、调用历史开关。
2. **模型服务（localhost / GLM）**：一键套用 5 套预设模板（智谱 GLM / 本机 Ollama / 本机 LiteLLM `:4000` / DeepSeek / Claude）、**⚡ 连通性与首字测速**、`⌘K` 命令生成专用通道绑定、API Key 写入 macOS 钥匙串。
3. **终端命令与看板**：可视化增删改查自定义命令、管理自动扫描项别名/隐藏状态、手动同步 Paste 收藏看板并查看 Schema 状态。
4. **提示词与动作**：增删改查提示词片段与划词动作，支持选择输出模式（面板展示 / 替换选区 / 复制结果 / 解析日程 / **直接复制原文** / **直接存入 Obsidian**）。
5. **调用历史台账**：按类型筛选并检索 AI 划词与生命令记录（需在「通用与存储」开启 `keep_history` 后才写入）。

<p align="center"><img src="docs/screenshots/settings-general.png" width="760" alt="管理中心：通用与存储页"></p>
<p align="center"><img src="docs/screenshots/settings-providers.png" width="760" alt="管理中心：模型服务页（支持 localhost 与 GLM 预设及连通测速）"></p>
<p align="center"><img src="docs/screenshots/settings-prompts.png" width="760" alt="管理中心：提示词与动作管理页"></p>

---

## 四层本机存储与隐私边界

全部数据 **100% 存储在本地**，不依赖任何云端或外部后台服务：

| 数据层 | 默认路径 | 说明 |
|---|---|---|
| 提示词与全局设置 | `~/.config/promptdock/prompts.yaml` | 纯文本 YAML，**可在设置中自由切换目录**（切换时自动拷贝防丢数） |
| 终端命令与覆盖层 | `~/.config/promptdock/commands.yaml` | 与 `prompts.yaml` 同目录，存 `custom` 自定义/AI 沉淀命令与 `overrides` 口语别名 |
| 服务器与凭据隔离库 | `~/.secrets/promptdock-pinboards.json` | 强制 `0600` 权限，独立于配置目录，**禁止外发模型或进同步盘** |
| 频次与调用台账 | `~/Library/Application Support/PromptDock/` | `usage.sqlite`（Frecency 排序，不含正文）、`history.sqlite`（默认关闭，开启 `keep_history: true` 后写入）、`favorites.json` |
| 模型 API Key | macOS 系统钥匙串（Keychain） | 绝不写入明文配置文件 |

---

## URL Scheme 外部唤起

支持通过 `promptdock://` 从脚本、浏览器扩展或自动化工具唤起：

- `promptdock://commands` / `promptdock://commands?q=关键词`：直达终端命令面板并预填搜索词
- `promptdock://actions`：读取当前选区打开划词动作面板
- `promptdock://action?text=原文&run=translate`：直接带文本打开动作面板（可选指定动作 ID 自动执行）
- `promptdock://schedule?text=明天下午三点开会`：打开自然语言建日程确认流程
- `promptdock://settings?tab=general|providers|commands|prompts|history`：打开管理中心指定页签

---

## 构建、安装与测试

环境要求：macOS 14+、Xcode Command Line Tools（Swift 6）。

```bash
# 运行全部单元测试（PromptDockCore Swift Testing）
make test

# 泄露与仓库门禁检查（gitleaks + 黑名单 + 禁止提交类型）
make lint

# 编译、签名并安装到 ~/Applications/PromptDock.app
make install
```

首次使用请授予 **辅助功能（Accessibility）** 权限，用于全局快捷键后的选区读取与粘贴回填；如需使用一句话建日程/待办，按需授予系统日历与提醒事项权限。

从旧版工作台 `cmdx` 迁移存量看板与口语词典：

```bash
python3 scripts/migrate_from_cmdx.py --dry-run
python3 scripts/migrate_from_cmdx.py
```

详细架构、字段规格与工程约束见 [`docs/spec.md`](docs/spec.md)（其中第 16 节为终端命令引擎完整规格）。
