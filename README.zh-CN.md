<h1 align="center">PromptDock</h1>

<p align="center">
  macOS 原生菜单栏提示词管理器。<br/>
  在任何输入框里按 <strong>⌥Space</strong> 呼出面板，搜索提示词后回车直接粘贴；选中一段文字按 <strong>⌥⇧Space</strong>，调用大模型改写、翻译、建日程、一键存为提示词或运行 0ms 本地脚本。
</p>

<p align="center">
  <a href="README.md">English</a> · <strong>简体中文</strong> · <a href="https://promptdock.org">官网</a> · <a href="https://github.com/jemry/promptdock/releases/latest">下载</a>
</p>

<p align="center"><img src="docs/screenshots/prompt-panel.png" width="780" alt="提示词面板：左侧搜索结果，右侧预览内容"></p>

- **快速查找**：未输入搜索词时严格按设置页排好的顺序展示（固定 ⌘1~⌘0 肌肉记忆）；输入搜索词后模糊匹配标题、关键词、标签和内容，中文标题还支持拼音与首字母（`pcwt` → 排查问题），结合使用频次综合排序
- **面板内维护**：⌥Space 面板底栏 ⊕ 新增、条目右键编辑/删除，保存即写入 YAML 生效，不用打开配置文件
- **✨ 智能导入与管理**：选中单条或多条提示词按 **⌥⇧Space** 选择默认动作「存为提示词」（`output: save_prompt`），默认 0ms 原样直进确认页（`⌘↩` 秒存，无需等模型）；需要拆多条、提关键词或自动分类时再一键点「✨ AI 整理 / 拆分」（也支持在设置 → 提示词与动作页点 ✨ 粘贴文章或导入 `.md`/`.txt`），本地计算诚实 Diff 与查重；列表支持分组 / 不分组（平铺）切换、按添加/修改时间（`created_at`/`updated_at`）或标题排序、「新导入」一键筛选与多选批量归组/删除
- **✨ 一键生成**：关键词可由大模型从内容自动提炼；任意条目可对剪贴板文本直接执行，结果在面板内流式显示
- **占位符**：提示词里写 `{{天数}}`，粘贴后光标自动停在这里并选中，直接输入即可替换
- **选中文字动作**：润色、翻译、精简……流式显示结果，回车替换原文，⌘↩ 复制；生成中/完成后均可 ← 返回动作列表，换动作对同段文字重跑
- **朗读**：动作面板可朗读选中的原文，结果页可朗读模型输出，遇到不认识的名词先听发音再让模型解释；短英文自动标注模型给的 IPA 音标与中文释义，喇叭固定在右端，读完自动回弹、按句停顿
- **收藏词汇**：结果页 ⭐ 一键归档到 Markdown 词汇表，解释先经模型提炼成精简要点，自动去重。默认写到 Obsidian 当前仓库的「词汇表」目录，没装 Obsidian 则写到 `~/Documents/PromptDock/词汇表`；目录和拆分方式（不拆分 / 按月 / 按天）可在设置 → 通用里改
- **一句话建日程**：选中「明天下午3点和老王对方案」这类文字（或直接输入），模型解析成日程或待办，确认卡上核对后 ↩ 写入系统「日历」/「提醒事项」，⌘Z 可撤销。动作设 `output: schedule` 即可，建议配本机模型
- **免模型动作**：动作设 `output: copy_raw` 直接复制选中的原文，`output: obsidian_clip` 把原文直接存进笔记目录，都不调用模型；结果页「📑 存入笔记」把原文和模型结果一起归档（按主题 / 月 / 天 / 每条一个文件拆分）
- **终端命令（可选，默认关闭）**：在设置里开启后，面板多出「终端命令」页：检索命令、填参数、投递到终端（只上屏不回车）；可选扫描 `~/.zshrc`、`~/scripts`、Paste 收藏看板，⌘K 让模型生成命令，⌘E 解释命令。详见下方「终端命令」
- **脚本动作**：去换行、提取链接这类确定性处理用一段 JavaScript 在本地完成，毫秒级出结果，不调用模型、选区不外发。设置页里用一句话描述需求，点「✨ 用模型生成脚本」，试运行确认后保存；脚本在沙箱里运行，没有文件和网络能力
- **多模型**：同时支持 Anthropic 和 OpenAI 兼容协议（DeepSeek、Ollama 本地模型等），每个动作可以指定不同的服务和模型
- **调用历史**：`keep_history: true` 开启后记录每次动作的输入与输出（本地 SQLite，最近 200 条），菜单栏随时回看复制
- **主题配色**：低饱和深松绿主题色贯穿面板、设置与历史窗口；面板固定浅色毛玻璃（深色壁纸下也干净），选中行淡绿底 + 内描边 + 左侧指示条，悬停为中性浅底
- **纯文本配置**：所有提示词和设置都在一个 YAML 文件里，保存后自动生效，方便用 git 管理；也可以在设置窗口里编辑
- API Key 存在系统钥匙串，不写入配置文件和日志

### 设置窗口

| 通用 | 模型服务 | 提示词 |
|---|---|---|
| <img src="docs/screenshots/settings-general.png" alt="通用设置：快捷键、粘贴、模型、网络"> | <img src="docs/screenshots/settings-providers.png" alt="模型服务：协议、地址、模型、API Key"> | <img src="docs/screenshots/settings-prompts.png" alt="提示词编辑：标题、类型、关键词、内容"> |

## 下载安装

需要 macOS 15 及以上，Apple 芯片与 Intel 均可。

1. 从 [Releases](https://github.com/jemry/promptdock/releases/latest) 下载 `PromptDock-x.y.z.dmg`，打开后把 PromptDock 拖进「应用程序」
2. **首次打开**：本应用未经 Apple 公证（需要付费开发者账号），双击会提示「无法验证开发者」。任选一种方式放行：
   - 系统设置 → 隐私与安全性 → 页面底部找到 PromptDock → 点「仍要打开」
   - 或在终端执行：`xattr -dr com.apple.quarantine /Applications/PromptDock.app`
3. 按提示授予「辅助功能」权限，粘贴和读取选中文字都依赖它
4. 按 ⌥Space 试试；使用选中文字动作前，在菜单栏 → 设置… → 模型服务 中填入 API Key

**升级提示**：每个版本的签名都不同，升级后需要重新授予辅助功能权限。在系统设置 → 隐私与安全性 → 辅助功能 中删除旧的 PromptDock，再重新添加。

## 从源码编译

需要 Swift 6 工具链（安装 Xcode 或 Command Line Tools）。

### 1. 创建签名证书（只需一次）

macOS 的辅助功能授权和应用签名绑定。用固定的自签名证书签名，重新编译后授权不会失效。

1. 打开「钥匙串访问」→ 菜单「钥匙串访问 → 证书助理 → 创建证书…」
2. 名称填 `PromptDock Dev`，身份类型选「自签名根证书」，证书类型选「代码签名」
3. 终端执行 `security find-identity -p codesigning`（不要加 `-v`），能看到 `"PromptDock Dev" (CSSMERR_TP_NOT_TRUSTED)` 即可。「不受信任」是正常的，不影响本地使用

不想建证书也可以用临时签名：`make install SIGN_ID=-`。代价是每次重新编译后都要重新授权辅助功能。

### 2. 编译安装

```sh
git clone https://github.com/jemry/promptdock.git
cd promptdock
make install      # 编译、签名，安装到 ~/Applications 并启动
```

首次启动后：

1. 系统会提示授予「辅助功能」权限（系统设置 → 隐私与安全性 → 辅助功能），粘贴和读取选中文字都依赖它
2. 菜单栏出现图标，按 ⌥Space 试试
3. 菜单栏 → 设置… → 模型服务，填入 API Key（使用选中文字动作才需要）

## 使用

| 操作 | 说明 |
|---|---|
| ⌥Space | 提示词面板：输入关键词搜索（中文标题支持拼音/首字母），↑↓ 选择，↩ 粘贴，⌘↩ 复制，数字 1-9 直选、0 选第 10 条，双击条目直接粘贴，Esc 关闭 |
| ⌥⇧Space | 动作面板：先选中文字再按。选择动作后回车开始生成，完成后 ↩ 替换原文，⌘↩ 复制；读不到选区时可直接在输入框输入要处理的内容（⌥↩ 换行；内容有多行时 ↑↓ 先在文字里移动光标，到首行/末行再切换动作） |
| ⌥⇧Space → 存为提示词 | 默认动作（`output: save_prompt`）：选中单条或多条提示词一键保存进词库。默认 0ms 原样直进确认页（`⌘↩` 秒存，不调模型）；需要拆多条、提关键词或自动归类时点「✨ AI 整理 / 拆分」，本地计算诚实 Diff、查重并支持一键还原原文 |
| 底栏 ⊕ / 条目右键 | 新增提示词（名称、关键词、内容，⌘↩ 保存）；右键菜单可编辑、删除该条 |
| 关键词旁 ✨ | 表单里用默认模型从「内容」提炼搜索关键词 |
| 条目 ✨ | 剪贴板文本 + 该条提示词直接发给模型，面板内流式显示，↩ 复制；发送前提示条显示剪贴板前 40 字供核对，剪贴板没有文本时按钮置灰（悬停有提示） |
| ← | 生成中/完成后返回列表：取消请求、保留选区，换动作对同段文字重跑；在输入框中照常移动光标 |
| 🔊 | 朗读选中原文（动作面板）或模型输出（结果页），再点 ⏹ 停止；关面板自动停。短英文朗读时左侧标注模型给的 IPA 音标 + 简要中文释义 |
| ⭐ | 结果页收藏到词汇表：解释先经模型提炼成精简要点再写入，默认每月一个文件、按天分组、文件内去重，最新在最上；提示条显示写入路径 |
| 菜单栏 → 设置… | 编辑通用设置（含开机自启开关，与菜单栏状态实时同步）、模型服务、终端命令和提示词/动作；命令页与提示词页均支持拖拽、↑↓ 按钮与右键置顶调序 |
| 设置 → 提示词与动作 | 顶栏点 ✨ 粘贴文章或导入 `.md`/`.txt` 批量整理入库；支持「分组 / 平铺」切换、按手动序/添加时间/修改时间/标题排序、「✨ 新导入」一键筛选与 ☑ 通用多选批量归组/删除；若删掉了「存为提示词」可在 ＋ 菜单一键重新添加 |
| 菜单栏 → 新建日程… | 打开动作面板的输入模式并预选日程动作，输入一句话后 ↩ 解析；确认卡上 ⇥ 切换日程/待办，↩ 写入，写入后 ⌘Z 撤销 |
| 菜单栏 → 调用历史… | 回看最近 200 条动作的输入与输出（需在配置里开启 keep_history），可复制、清空 |
| 菜单栏 → 默认服务 | 快速切换默认使用的模型服务 |
| `open promptdock://panel` | 从脚本或其他工具呼出面板 |

### 终端命令（可选）

默认关闭，在 设置 → 通用与存储 →「终端命令」里开启。开启前，面板和快捷键的行为与上表完全一致。

| 开关 | 作用 |
|---|---|
| 启用终端命令 | 面板顶部出现「终端命令 / 划词动作 / 提示词库」三个页，⇥ 在页之间切换；⌥Space 打开时落在的默认页可在「打开时默认页」里配置（终端命令关闭时不生效）（⌥C 直达、划词动作等显式入口不受影响）；自带 5 条通用排障命令，可自己新增 |
| 扫描 `~/.zshrc` | 把 alias 和函数列为命令；只读，`export` 和变量赋值行不读取；可在设置里追加其他 Shell 配置文件（如 `~/.zsh/aliases.zsh`） |
| 扫描 `~/scripts`、`~/.local/bin` | 把脚本列为命令，标题取文件头注释或目录下的 README.md；可在设置里追加其他脚本目录 |
| 读取 Paste 收藏看板 | 只读 Paste.app 的数据库，内容只在内存中；可能触发系统授权 |
| ⌘K 让模型生成命令 | 把搜索框里的文字发给模型，生成 1~3 条候选命令 |
| 命令页直达快捷键 | 可选，留空不注册 |

Shell 文件、`commands.yaml` 有改动或脚本目录增删文件时自动重扫，不用重启应用；只改了脚本内容（如头注释标题）时在设置页点「重扫」。

| 操作（命令页） | 说明 |
|---|---|
| ↩ | 前台是终端时粘贴到命令行，**不自动回车**；不是终端时复制。多行命令只复制 |
| ⇧↩ | 强制送到终端 |
| ⌘↩ | 复制 |
| ⌘E | 解释选中的命令。Paste 条目、凭据、`.zshrc` 的别名和函数只在本地显示说明，不发给模型 |
| ⌘K | 用搜索框里的描述生成命令 |

自定义命令和对扫描条目的修改保存在 `prompts.yaml` 同目录的 `commands.yaml`（覆盖层）：可覆盖 `title`、`category`、`keywords`、`hidden`、`sensitive` 等字段；手动拖拽或右键调整的跨来源顺序持久化在顶层 `order` 字段中（未调序时不写出，随时可在设置页点「默认序」恢复）。`sensitive: true` 用于手工标记敏感（设置页编辑区的「🔒 敏感」勾选框效果相同）——读取器按 Paste 条目的原始标题与看板名自动判定凭据，标题不含关键词的漏网条目用它兜底：标记后参数剥离、⌘E 不发送、副标题打码、内容正文不参与搜索（标题与关键词仍可检索），Paste 原文不变。

## 配置

配置文件位于 `~/.config/promptdock/prompts.yaml`，首次启动时自动生成示例（见 [`Resources/prompts.example.yaml`](Resources/prompts.example.yaml)）。可以手工编辑，也可以把它换成软链接，指向你自己的 git 仓库。

```yaml
version: 1

settings:
  llm:
    provider: deepseek            # 默认服务
  keep_history: true              # 可选：记录调用历史（输入与输出全文，本地保存最近 200 条）
  commands:                       # 可选：终端命令，默认全部关闭
    enabled: true
    scan_zshrc: true
  clip_archive:                   # 可选：「存入笔记」目录，留空自动用 Obsidian 当前仓库/剪藏/划词收集
    split: topic                  # topic 按主题（默认）/ month / day / single
  vocabulary:                     # 可选：⭐ 词汇表，也可在设置 → 通用里改
    dir: ~/Notes/词汇表            # 留空自动：Obsidian 当前仓库/词汇表，没有则 ~/Documents/PromptDock/词汇表
    split: month                  # none 不拆分 / month 按月（默认）/ day 按天
  providers:
    deepseek:
      protocol: openai            # openai 或 anthropic
      base_url: https://api.deepseek.com
      model: deepseek-flash
    ollama:                       # 本地模型，无需 Key
      protocol: openai
      base_url: http://localhost:11434/v1
      model: qwen3

prompts:
  # 提示词：⌥Space 选中后粘贴
  - id: slow-pr
    title: 慢 PR 分析
    keywords: [pr, 性能]
    content: |
      分析最近 {{7}} 天里最慢的 PR，找出可以优化的地方。

  # 动作：⌥⇧Space 处理选中文字，{selection} 替换为选中内容
  - id: to-english
    title: 翻译成英文
    type: action
    keywords: [fy, translate]
    provider: ollama              # 可选，不写则用默认服务
    output: replace               # replace / copy / show / schedule / save_prompt / copy_raw / obsidian_clip
    content: |
      把下面的文字翻译成自然的英文：
      {selection}

  # 默认导入动作：把选中的单条或多条提示词保存进词库（0ms 直进确认页，按需 AI 整理/拆分）
  - id: save-as-prompt
    title: 存为提示词
    type: action
    keywords: [保存, 存为提示词, 导入, save, prompt]
    output: save_prompt
    content: |
      将选中的内容整理并保存为提示词（多条时自动拆分为多条）：
```

> 说明：通过应用新增、导入或修改的条目会自动记录可选的 `created_at` / `updated_at`（UTC ISO-8601 时间戳），用于设置页按添加或修改时间排序；手写 YAML 可省略。

完整字段说明见 [`docs/spec.md`](docs/spec.md)。

## 权限与隐私

- **辅助功能权限**：用于模拟 ⌘V 粘贴、读取选中文字（必要时模拟 ⌘C）、粘贴后移动光标
- **网络**：只在执行 AI 动作时，把选中文字和提示词发送给你配置的模型服务；粘贴提示词、默认「存为提示词」直进确认页、本地 JS 脚本与 Obsidian 剪藏均不联网。主动点击「✨ AI 整理 / 拆分」时仅发送输入文本与现有分组/分类名称（用于归类），绝不发送已有提示词正文。终端命令开启后，⌘K 只发送搜索框里的文字，⌘E 只发送选中的那一条命令（Paste 条目、凭据、`.zshrc` 的别名和函数不发送）；本机命令列表从不发送
- **API Key**：存在系统钥匙串；地址是明文 http 且不是本机时拒绝发送 Key
- **剪贴板**：粘贴时临时借用剪贴板，并标记为临时内容（剪贴板历史工具会跳过），完成后恢复原内容
- **本地数据**：使用记录存在 `~/Library/Application Support/PromptDock/usage.sqlite`（只记录条目 id、时间和粘贴/复制方式，保留 180 天），最近导入标记存在 `recent_imports.json`（只记录条目 id），日志在 `~/Library/Logs/PromptDock/app.log`（不记录文字内容和 Key）。Paste 看板只在内存中读取，不写入任何文件。调用历史默认关闭，`keep_history: true` 开启后存在 `history.sqlite`（记录动作的输入与输出全文，最近 200 条，仅本机）

## 已知限制

- 密码框等安全输入状态下，系统会拦截快捷键和模拟粘贴
- 占位符定位靠模拟方向键：粘贴时会自动缩进的编辑器、会吞掉换行的单行输入框里，光标位置可能有偏差
- 部分应用不支持读取选中文字的辅助功能接口，此时会模拟 ⌘C 读取；VS Code 等编辑器在未选中文字时 ⌘C 会复制整行

## 开发

```sh
make test         # 单元测试
make install      # 编译并重新安装
make hooks        # 启用提交前泄露检查（每个 clone 执行一次，需要 brew install gitleaks）
make dmg          # 打包发布用的 dmg（通用二进制、临时签名）
make lint         # 手动执行泄露检查：密钥、个人信息黑名单、禁止提交的文件类型
```

发布新版本：`git tag v0.2.0 && git push origin v0.2.0`，GitHub Actions 会自动编译、打包 dmg 并创建 Release。

个人信息黑名单写在 `.git/info/leak-denylist`（每行一个正则，不会被提交）。GitHub Actions 在每次推送时用 gitleaks 检查密钥。

`PromptDockCore` 是纯逻辑层（解析、排序、请求构造等），都有单元测试；`PromptDock` 是 AppKit/SwiftUI 界面层。设计文档在 [`docs/spec.md`](docs/spec.md)。

## 许可证

[MIT](LICENSE)
