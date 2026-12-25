(() => {
  const I18N = {
    zh: {
      nav_features: '核心特性',
      nav_screens: '界面预览',
      nav_config: 'YAML 配置',
      nav_install: '安装指南',
      nav_download: '下载',
      eyebrow: '开源免费 · MIT · 99.5% 原生 Swift · macOS 15+',
      hero_title_pre: '按下 ',
      hero_title_post: '，提示词即刻落笔。',
      hero_lead:
        'macOS 原生菜单栏提示词管理器。任意输入框秒搜粘贴，支持中文拼音首字母与占位符定位；选中文字按 ⌥⇧Space 润色、翻译、建日程、一键存为提示词（0ms 直存或按需 AI 拆多条）或运行 0ms 本地脚本。',
      cta_download: '免费下载 macOS 版',
      cta_github: '查看 GitHub 源码',
      meta_universal: 'Apple Silicon & Intel 通用包',
      meta_local: '纯文本 YAML · 可 Git 同步',
      meta_keychain: 'API Key 存系统钥匙串',
      meta_mit: 'MIT 永久开源免费',
      tab_prompt: '提示词面板 ⌥Space',
      tab_action: '划词动作 ⌥⇧Space',
      tab_shot: '实机截图',
      stage_hint: '可直接输入拼音首字母试试：dmsc / pr / rs',
      search_placeholder_prompt: '搜索提示词标题、关键词或拼音首字母…',
      search_placeholder_action: '搜索划词动作（如：润色、存为提示词、日程、换行）…',
      selection_label: '已选中原文：',
      selection_sample: '我们下周三下午3点开会同步PromptDock官网发布和v1.0计划',
      btn_paste: '↩ 粘贴提示词',
      btn_copy: '⌘↩ 复制',
      btn_run_action: '↩ 试跑动作',
      btn_clip: '✨ 处理剪贴板',
      footer_paste: '粘贴',
      footer_copy: '复制',
      footer_switch: '切换模式',
      footer_close: '关闭',
      wf_kicker: '两个快捷键，覆盖全部高频工作流',
      wf_title: '不切窗口、不翻笔记，就在光标处完成',
      wf_desc: '原生 AppKit + SwiftUI 打造的常驻菜单栏工具，毫秒级呼出，失焦即收起，用完自动还原你的剪贴板。',
      wf1_pill: '高频输入 · 0 联网',
      wf1_title: '提示词面板',
      wf1_desc: '面向重复输入的提示词模板、代码审查清单与提问框架，固定肌肉记忆与模糊检索兼得。',
      wf1_l1: '未搜索时严格按你的排序展示，⌘1~⌘0 盲打直选',
      wf1_l2: '模糊匹配标题、关键词、标签与内容，支持拼音首字母（pcwt → 排查问题）',
      wf1_l3: '支持 {{天数}} 占位符与 {{now|yyyy-MM-dd}} 动态变量，粘贴后自动选中待填项',
      wf1_l4: '面板底栏 ⊕ 随手新增编辑；设置页支持分组 / 平铺视图、时间排序与多选批量整理',
      wf2_pill: '选中文字 · 流式处理',
      wf2_title: '划词动作面板',
      wf2_desc: '在任意应用选中文字即可唤起，流式查看结果，回车直接替换原文，也支持完全不走大模型的本地动作。',
      wf2_l1: '润色、翻译、解释、精简流式输出；↩ 替换原文，⌘↩ 复制，← 换动作重跑',
      wf2_l2: '内置 🔊 语音朗读（短英文自动标注 IPA 音标与释义）和 ⭐ 一键归档词汇表',
      wf2_l3: '一句话建日程：选中自然语言时间，确认卡 ↩ 写入系统「日历」/「提醒事项」',
      wf2_l4: '内置「存为提示词」（0ms 秒存 / 按需 AI 拆多条）、Obsidian 剪藏与 0ms 沙箱 JS 脚本',
      bento_kicker: '为重度效率用户打磨的细节',
      bento_title: '轻如原生配件，强如个人 AI 控制台',
      bento_desc: '没有云端账号、没有订阅墙、没有 Electron 内存占用——所有能力围绕本地文件与键盘效率构建。',
      b1_title: '多模型通道 & 本机 Ollama 零延迟直连',
      b1_desc: '同时兼容 Anthropic 与 OpenAI 协议，每条动作可单独指定模型与思考深度（如改写任务关闭 thinking 提速）；API Key 仅存于 macOS 系统钥匙串。',
      b2_title: '0ms 本地 JS 脚本动作',
      b2_desc: '去换行、提取链接、格式化 JSON 等确定性处理在本地沙箱直接完成，不调用模型、选区绝不外发；还可用一句话让模型自动生成并试运行脚本。',
      b3_title: '一句话写入系统日历与提醒',
      b3_desc: '选中「明天下午3点和老王对方案」或手动输入，模型结构化解析为日程/待办，确认卡按 ⇥ 切换类型、↩ 写入，支持 ⌘Z 撤销。',
      b4_title: 'Obsidian 剪藏 & 自动去重词汇表',
      b4_desc: '遇到生词先 🔊 听发音再解释，点 ⭐ 经模型提炼要点后归档到 Obsidian 词汇表（支持按月/按天自动拆分去重）；「存入笔记」一键双存原文与输出。',
      b5_title: '可选「终端命令」面板（默认关闭）',
      b5_desc: '只读扫描 ~/.zshrc 别名/函数、~/scripts 脚本与 Paste 收藏看板；回车仅上屏不误执行，⌘K 生成命令、⌘E 安全解释，敏感凭据永不外发。',
      b6_title: '✨ 智能导入 & 现代词库管理',
      b6_desc: '选中文章里的好提示词按 ⌥⇧Space「存为提示词」，默认 0ms 原样直进确认页秒存；多条合集或 .md/.txt 文档一键「✨ AI 整理 / 拆分」，自动归类、识别动作、本地计算诚实 Diff 与查重。列表支持分组/平铺、时间排序、「新导入」筛选与多选批量整理。',
      b6_p1: '0ms 原样秒存',
      b6_p2: '按需 AI 拆多条',
      b6_p3: '本地诚实 Diff & 查重',
      b6_p4: '分组/平铺 · 时间排序 · 多选',
      screens_kicker: '真实 macOS 原生界面',
      screens_title: '低饱和深松绿，克制耐看的浅色毛玻璃',
      screens_desc: '面板固定浅色毛玻璃确保在任何壁纸下都通透清晰，设置中心遵循 macOS 原生视觉语言。',
      s_tab_1: '提示词面板',
      s_tab_2: '提示词与动作',
      s_tab_3: '多模型服务',
      s_tab_4: '通用与快捷键',
      s_cap_1: '⌥Space 呼出提示词面板：左侧快捷键索引与拼音模糊检索，右侧实时预览、一键粘贴或直接处理剪贴板。',
      s_cap_2: '统一管理提示词片段与划词动作：支持分组 / 平铺视图、按手动序/时间/标题排序、✨ 智能导入（0ms 直存或 AI 拆多条 + Diff）与 ☑ 多选批量整理，保存自动备份 prompts.yaml。',
      s_cap_3: '内置 Claude、DeepSeek、智谱 GLM 与本机 Ollama 快捷模板，支持连通性测试与系统钥匙串安全托管 Key。',
      s_cap_4: '自定义全局快捷键、智能分流、剪贴板自动恢复延迟、本机直连代理与可选终端命令开关。',
      yaml_kicker: '纯文本优先 · 开发者友好',
      yaml_title: '全部配置就是一个 prompts.yaml',
      yaml_desc: '你可以在设置窗口里可视化维护，也可以直接用编辑器改写，甚至把它软链到你的 dotfiles 仓库用 Git 跨设备同步，保存即热加载生效。',
      yaml_p1: '保存时自动备份原文件为 prompts.yaml.bak，无惧手误',
      yaml_p2: '支持软链接到你的 Git 私有仓库，多台 Mac 无缝同步',
      yaml_p3: '调用历史与频次统计全部存本机 SQLite，零云端同步',
      copy: '复制',
      copied: '已复制',
      trust_kicker: '隐私与原生架构承诺',
      trust_title: '你的文本和密钥，只属于你的 Mac',
      t1_title: '系统钥匙串存 Key',
      t1_desc: 'API Key 只写入 macOS Keychain，绝不落盘到 YAML 配置或日志；非本机明文 HTTP 自动拒绝发 Key。',
      t2_title: '粘贴零联网',
      t2_desc: '提示词检索、粘贴、默认「存为提示词」、本地 JS 脚本与 Obsidian 剪藏全部离线完成；仅主动触发 AI 动作或「✨ AI 整理」时才直连你配置的模型（且不外发已有提示词正文）。',
      t3_title: '无痕借用剪贴板',
      t3_desc: '粘贴时写入系统临时标记（跳过剪贴板历史工具记录），默认 500ms 后自动恢复你原本的剪贴板内容。',
      t4_title: '99.5% 原生 Swift',
      t4_desc: 'AppKit + SwiftUI 原生编译，通用二进制同时支持 Apple Silicon 与 Intel，轻巧省电、秒开秒关。',
      install_kicker: '三步上手',
      install_title: '现在就装进你的 macOS 菜单栏',
      install_desc: '需要 macOS 15 及以上。完全开源免费，可下载预编译 DMG 或从源码 1 分钟自编译。',
      step1_title: '下载并拖入应用程序',
      step1_desc: '从 GitHub Releases 下载最新版 Universal DMG，双击后将 PromptDock 拖进「应用程序」。',
      step2_title: '首次打开放行',
      step2_desc: '因开源项目未购买 Apple 公证证书，首次打开可在「系统设置 → 隐私与安全性」点仍要打开，或终端运行：',
      step3_title: '授予辅助功能权限',
      step3_desc: '按提示开启「辅助功能」权限（用于模拟粘贴与读取选中文字），随后按 ⌥Space 即可开始使用。',
      source_hint: '偏好从源码编译？安装 Swift 6 / Command Line Tools 后执行：',
      footer_note: 'MIT 开源协议 · 为 macOS 菜单栏而生',
      footer_releases: '版本发布',
      footer_spec: '设计文档',
      footer_issues: '反馈问题',
      toast_copied: '已复制到剪贴板',
      toast_pasted: '已模拟粘贴到光标处（原剪贴板 500ms 后自动恢复）',
    },
    en: {
      nav_features: 'Features',
      nav_screens: 'Screenshots',
      nav_config: 'YAML Config',
      nav_install: 'Install',
      nav_download: 'Download',
      eyebrow: 'Open Source · MIT · 99.5% Native Swift · macOS 15+',
      hero_title_pre: 'Press ',
      hero_title_post: '. Prompts right at your cursor.',
      hero_lead:
        'A native macOS menu bar prompt manager. Search and paste prompts into any input in milliseconds—or select text and hit ⌥⇧Space to rewrite, translate, schedule, save as prompt (0ms direct or AI split), or run 0ms local JS scripts.',
      cta_download: 'Download for macOS',
      cta_github: 'View on GitHub',
      meta_universal: 'Universal (Apple Silicon & Intel)',
      meta_local: 'Plain-text YAML · Git-friendly',
      meta_keychain: 'API Keys in macOS Keychain',
      meta_mit: 'Free & Open Source (MIT)',
      tab_prompt: 'Prompts ⌥Space',
      tab_action: 'Selection Actions ⌥⇧Space',
      tab_shot: 'Real Screenshot',
      stage_hint: 'Try typing right here: review / pr / polish / schedule',
      search_placeholder_prompt: 'Search prompts by title, keyword, or pinyin initials…',
      search_placeholder_action: 'Search selection actions (polish, save prompt, schedule, script)…',
      selection_label: 'Selected text:',
      selection_sample: 'Let us meet next Wed 3pm to align on PromptDock launch and v1.0 roadmap',
      btn_paste: '↩ Paste Prompt',
      btn_copy: '⌘↩ Copy',
      btn_run_action: '↩ Run Action',
      btn_clip: '✨ Run on Clipboard',
      footer_paste: 'Paste',
      footer_copy: 'Copy',
      footer_switch: 'Switch Mode',
      footer_close: 'Close',
      wf_kicker: 'Two shortcuts for your entire AI text workflow',
      wf_title: 'Stay in flow—no tab switching, no copy-paste juggling',
      wf_desc: 'Built natively with AppKit & SwiftUI. Pops up instantly above any app, dismisses on blur, and restores your clipboard automatically.',
      wf1_pill: 'Instant Paste · 100% Offline',
      wf1_title: 'Prompt Panel',
      wf1_desc: 'Keep your best prompt templates, review checklists, and system instructions a single keystroke away.',
      wf1_l1: 'Preserves your exact order before typing—⌘1 to ⌘0 for pure muscle memory',
      wf1_l2: 'Fuzzy search across title, keywords, tags & body, plus Chinese pinyin initials',
      wf1_l3: 'Supports {{placeholders}} (auto-selected after paste) and {{now|format}} variables',
      wf1_l4: 'Add/edit inline via ⊕, or organize in Settings with grouped/flat view, time sorting & batch ops',
      wf2_pill: 'Selection · Streaming AI & Scripts',
      wf2_title: 'Action Panel',
      wf2_desc: 'Select text in any app and trigger streaming rewrites, translations, calendar parsing, or zero-LLM transforms.',
      wf2_l1: 'Stream results inline; press ↩ to replace in place, ⌘↩ to copy, ← to try another action',
      wf2_l2: 'Built-in 🔊 TTS readout with IPA phonetics and ⭐ one-click vocabulary archiving',
      wf2_l3: 'Natural-language scheduling: parse text into macOS Calendar / Reminders with ⌘Z undo',
      wf2_l4: 'Built-in "Save as Prompt" (0ms direct / on-demand AI split), Obsidian clip & 0ms sandboxed JS',
      bento_kicker: 'Crafted for power users',
      bento_title: 'Light as a system utility. Capable as your AI command deck.',
      bento_desc: 'No cloud account, no subscription paywall, no Electron bloat—built around local files and keyboard velocity.',
      b1_title: 'Multi-Model & Zero-Latency Local Ollama',
      b1_desc: 'Supports both Anthropic and OpenAI-compatible APIs (Claude, DeepSeek, GLM, Ollama). Override provider, model, or thinking effort per action—with keys locked in macOS Keychain.',
      b2_title: '0ms Local JS Script Actions',
      b2_desc: 'Deterministic text transforms (strip line breaks, extract URLs, clean markdown) run locally in a sandbox with zero network calls—and AI can draft the script for you from one sentence.',
      b3_title: 'One-Line macOS Calendar & Reminders',
      b3_desc: 'Highlight "Sync with Alex tomorrow 3pm" or type directly; PromptDock parses it into a confirmation card—hit ⇥ to toggle Event/Reminder and ↩ to save.',
      b4_title: 'Obsidian Vault & Deduplicated Vocabulary',
      b4_desc: 'Hear pronunciation with 🔊, distill definitions with ⭐ into Markdown vocabulary notes (split by month/day, auto-deduped), or archive selection + output straight to Obsidian.',
      b5_title: 'Optional Terminal Command Deck (Off by Default)',
      b5_desc: 'Read-only scan of ~/.zshrc aliases/functions, ~/scripts, and Paste pinboards. Pastes without auto-executing, generates commands via ⌘K, explains via ⌘E while keeping secrets local.',
      b6_title: '✨ Smart Import & Modern Library Management',
      b6_desc: 'Select any prompt on the web and hit ⌥⇧Space → "Save as Prompt" for a 0ms direct confirmation, or click "✨ AI Organize / Split" to split multi-prompt articles & .md/.txt files with honest local Diff, duplicate detection, and auto-categorization. Switch grouped/flat views, sort by timestamps, filter "New Imports", and batch-edit.',
      b6_p1: '0ms Direct Save',
      b6_p2: 'On-Demand AI Split',
      b6_p3: 'Honest Diff & Dedup',
      b6_p4: 'Grouped/Flat · Time Sort · Batch',
      screens_kicker: 'Native macOS Craft',
      screens_title: 'Restrained pine green on crisp frosted glass',
      screens_desc: 'A light frosted panel that stays legible over any wallpaper, paired with a native macOS settings experience.',
      s_tab_1: 'Prompt Panel',
      s_tab_2: 'Prompts & Actions',
      s_tab_3: 'Model Providers',
      s_tab_4: 'General Settings',
      s_cap_1: 'Hit ⌥Space anywhere: instant keyboard index & fuzzy search on the left, live preview & one-click actions on the right.',
      s_cap_2: 'Manage prompts & actions in one view: grouped or flat list, sort by manual order / time / title, ✨ Smart Import (0ms direct save or AI split with Diff), and ☑ multi-select batch editing.',
      s_cap_3: 'One-click presets for Claude, DeepSeek, GLM, and local Ollama, plus live connectivity test and Keychain storage.',
      s_cap_4: 'Configure global hotkeys, smart routing, clipboard auto-restore delay, proxy rules, and optional terminal commands.',
      yaml_kicker: 'Plain-Text First · Developer Friendly',
      yaml_title: 'Everything lives in one prompts.yaml',
      yaml_desc: 'Edit visually in Settings or directly in your favorite editor. Symlink it to your dotfiles repo to version and sync across Macs—saves hot-reload immediately.',
      yaml_p1: 'Automatic prompts.yaml.bak backup before every save',
      yaml_p2: 'Symlink straight to your private Git repo for multi-Mac sync',
      yaml_p3: 'Usage ranking and optional history stay 100% local in SQLite',
      copy: 'Copy',
      copied: 'Copied',
      trust_kicker: 'Privacy & Architecture',
      trust_title: 'Your text and API keys never leave your control',
      t1_title: 'macOS Keychain Only',
      t1_desc: 'API keys are stored exclusively in Keychain—never written to YAML or logs. Plaintext non-local HTTP is blocked.',
      t2_title: 'Offline Prompt Pasting',
      t2_desc: 'Searching, pasting, default "Save as Prompt", local JS scripts, and Obsidian clipping are 100% offline. AI actions and Smart Import only send the active snippet—never your existing prompt bodies.',
      t3_title: 'Invisible Clipboard Restore',
      t3_desc: 'Marks temporary pasteboard writes so clipboard managers ignore them, then restores your previous clipboard after 500ms.',
      t4_title: '99.5% Native Swift',
      t4_desc: 'Pure AppKit & SwiftUI universal binary for Apple Silicon and Intel. Tiny footprint, zero Electron overhead.',
      install_kicker: 'Get Started in 60 Seconds',
      install_title: 'Put PromptDock in your macOS menu bar',
      install_desc: 'Requires macOS 15 or newer. Download the universal DMG or build from source with Swift 6.',
      step1_title: 'Download & Drag to Applications',
      step1_desc: 'Grab the latest Universal DMG from GitHub Releases and drag PromptDock into your Applications folder.',
      step2_title: 'First-Launch Gatekeeper Note',
      step2_desc: 'PromptDock is unsigned/unnotarized open-source software. Allow it in Privacy & Security, or run:',
      step3_title: 'Grant Accessibility Permission',
      step3_desc: 'Enable Accessibility when prompted (needed for pasting & reading selected text), then press ⌥Space.',
      source_hint: 'Prefer building from source? With Swift 6 / Xcode Command Line Tools:',
      footer_note: 'MIT Licensed · Built natively for macOS',
      footer_releases: 'Releases',
      footer_spec: 'Spec Docs',
      footer_issues: 'Issues',
      toast_copied: 'Copied to clipboard',
      toast_pasted: 'Simulated paste at cursor (clipboard auto-restores in 500ms)',
    },
  };

  const DEMO_PROMPTS = [
    {
      id: 'code-review',
      cat: { zh: '常用', en: 'General' },
      color: '#9A6340',
      title: { zh: '代码审查', en: 'Code Review' },
      sub: 'review · cr · 审查 · dmsc',
      content: {
        zh: '请从正确性、可读性、性能三个方面审查以下代码，按严重程度排序列出问题，并给出修改建议：',
        en: 'Review the following code for correctness, readability, and performance. Rank issues by severity and provide concrete fixes:',
      },
    },
    {
      id: 'slow-pr',
      cat: { zh: '常用', en: 'General' },
      color: '#9A6340',
      title: { zh: '慢 PR 分析', en: 'Slow PR Analysis' },
      sub: 'pr · 性能 · mpr',
      content: {
        zh: '分析最近 {{7}} 天里最慢的 PR，找出可以优化的地方，并按影响面给出优先级清单。',
        en: 'Analyze the slowest PRs over the last {{7}} days, pinpoint bottlenecks, and prioritize optimizations by impact.',
      },
    },
    {
      id: 'evidence-first',
      cat: { zh: '常用', en: 'General' },
      color: '#9A6340',
      title: { zh: '先看证据再下结论', en: 'Evidence First' },
      sub: 'evidence · 证据 · xkzj',
      content: {
        zh: '有不确定的点先看代码；如果代码中没有依据，就停下来问我，不要做没有依据的推测。推断必须明确标注为推断。',
        en: 'Inspect the code before assuming. If evidence is missing, stop and ask me instead of guessing. Label any inference explicitly.',
      },
    },
    {
      id: 'im-slim',
      cat: { zh: '想象力', en: 'Creative' },
      color: '#3F7D5B',
      title: { zh: '十倍瘦身', en: '10x Simplification' },
      sub: '瘦身 · 精简 · sbss',
      content: {
        zh: '把当前项目整体缩小 {{10}} 倍——代码量、依赖数、文件数全部压缩。给我一份瘦身清单：砍什么、合并什么、重写什么。',
        en: 'Shrink this project by {{10}}x across LOC, dependencies, and files. Give a concrete cut/merge/rewrite plan with estimated savings.',
      },
    },
  ];

  const DEMO_ACTIONS = [
    {
      id: 'polish-zh',
      cat: { zh: '划词动作 · LLM', en: 'Selection Action · LLM' },
      color: '#8E4EC6',
      badge: 'claude',
      title: { zh: '中文润色', en: 'Polish Writing' },
      sub: '润色 · polish · rs',
      content: {
        zh: '润色下面这段文字，保持原意，书面、克制，无翻译腔：\n{selection}',
        en: 'Polish the text below—keep the original meaning, crisp and concise:\n{selection}',
      },
      stream: {
        zh: '下周三下午 3:00 召开同步会，重点对齐 PromptDock 官网上线事宜及 v1.0 迭代计划。',
        en: 'Let’s sync next Wednesday at 3:00 PM to align on the PromptDock website launch and v1.0 roadmap.',
      },
      meta: { zh: '流式输出 · 0.7s · ↩ 替换原文', en: 'Streaming · 0.7s · ↩ Replace in place' },
    },
    {
      id: 'save-as-prompt',
      cat: { zh: '智能导入 · 0ms 直存 / AI 拆分', en: 'Smart Import · 0ms Direct / AI Split' },
      color: '#3F7D5B',
      badge: '0ms / AI',
      title: { zh: '存为提示词', en: 'Save as Prompt' },
      sub: '保存 · 存为提示词 · 导入 · save · cw',
      content: {
        zh: '选中单条或多条提示词一键入库：默认 0ms 原样直进确认页（⌘↩ 秒存）；需要拆多条、归类或标 Diff 时再点「✨ AI 整理 / 拆分」。',
        en: 'Save selected text straight into your prompt library: opens confirmation in 0ms (⌘↩ to save), or click "✨ AI Organize / Split" for multi-prompt splitting, categorization & honest Diff.',
      },
      stream: {
        zh: '✨ 导入确认页已打开（0ms · 未调用模型）\n标题：会议同步提示词  |  类型：提示词片段  |  原文完全一致\n⌘↩ 立即保存入库  ·  或点「✨ AI 整理 / 拆分」自动归类与提炼关键词',
        en: '✨ Review Sheet Opened (0ms · Offline)\nTitle: Meeting Sync Prompt  |  Type: Snippet  |  Exact original\n⌘↩ Save Now  ·  or click "✨ AI Organize / Split" to categorize & extract keywords',
      },
      meta: { zh: '0ms 直存 · 按需 AI 拆分 · 本地 Diff', en: '0ms Direct · On-Demand AI Split · Local Diff' },
    },
    {
      id: 'add-schedule',
      cat: { zh: '划词动作 · 日程卡片', en: 'Selection Action · Schedule' },
      color: '#8E4EC6',
      badge: 'ollama',
      title: { zh: '加入日程', en: 'Add to Calendar' },
      sub: '日程 · 待办 · schedule · rc',
      content: {
        zh: '将选中自然语言解析为系统「日历」或「提醒事项」，确认卡按 ↩ 直接写入，支持 ⌘Z 撤销。',
        en: 'Parse natural language into a macOS Calendar event or Reminder. Hit ↩ to save, ⌘Z to undo.',
      },
      stream: {
        zh: '📅 日历事件 · PromptDock 官网发布与 v1.0 计划同步\n🕒 下周三 15:00 – 16:00  |  ⇥ 切换为提醒事项  |  ↩ 写入系统日历',
        en: '📅 Calendar Event · PromptDock Launch & v1.0 Sync\n🕒 Next Wed 15:00 – 16:00  |  ⇥ Switch to Reminder  |  ↩ Save to Calendar',
      },
      meta: { zh: '本机 Ollama · 0.5s · 零数据出本机', en: 'Local Ollama · 0.5s · 100% On-Device' },
    },
    {
      id: 'join-lines',
      cat: { zh: '脚本动作 · 0ms 本地 JS', en: 'Script Action · 0ms Local JS' },
      color: '#3F7D5B',
      badge: '0ms JS',
      title: { zh: '去掉换行', en: 'Join Lines' },
      sub: '换行 · join · qhh · 本地脚本',
      content: {
        zh: 'function transform(text) {\n  return text.replace(/\\r?\\n/g, "");\n}',
        en: 'function transform(text) {\n  return text.replace(/\\r?\\n/g, "");\n}',
      },
      stream: {
        zh: '我们下周三下午3点开会同步PromptDock官网发布和v1.0计划（已移除全部多余换行符，不调用模型）',
        en: 'Let us meet next Wed 3pm to align on PromptDock launch and v1.0 roadmap (line breaks stripped locally, 0ms)',
      },
      meta: { zh: '沙箱 JS · 0ms · 不联网', en: 'Sandboxed JS · 0ms · Offline' },
    },
    {
      id: 'collect-raw',
      cat: { zh: '免模型动作 · Obsidian', en: 'Zero-LLM · Obsidian' },
      color: '#D99416',
      badge: 'Obsidian',
      title: { zh: '直接收藏到笔记', en: 'Clip to Obsidian' },
      sub: '收藏 · 剪藏 · obsidian · sc',
      content: {
        zh: '免模型直存：将选中原文连同时间戳写入 Obsidian 当前仓库的「剪藏/划词收集」目录。',
        en: 'Zero-LLM clip: appends selected text with timestamp directly into your active Obsidian vault.',
      },
      stream: {
        zh: '✓ 已归档至 ~/Vault/剪藏/划词收集/2026-12.md（不调用大模型，0ms 完成）',
        en: '✓ Archived to ~/Vault/Clippings/2026-12.md (zero LLM calls, instant)',
      },
      meta: { zh: '本地写入 · 0ms · 自动去重', en: 'Local Write · 0ms · Auto-deduped' },
    },
  ];

  const SCREENSHOTS = [
    { src: 'screenshots/prompt-panel.png', capKey: 's_cap_1' },
    { src: 'screenshots/settings-prompts.png', capKey: 's_cap_2' },
    { src: 'screenshots/settings-providers.png', capKey: 's_cap_3' },
    { src: 'screenshots/settings-general.png', capKey: 's_cap_4' },
  ];

  let lang = localStorage.getItem('pd_lang') || (navigator.language.startsWith('zh') ? 'zh' : 'en');
  if (!I18N[lang]) lang = 'zh';

  let mode = 'prompt'; // 'prompt' | 'action' | 'shot'
  let selectedIdx = 0;
  let query = '';
  let streamTimer = null;
  let activeShot = 0;

  const $ = (sel) => document.querySelector(sel);
  const $$ = (sel) => Array.from(document.querySelectorAll(sel));

  function t(key) {
    return (I18N[lang] && I18N[lang][key]) || I18N.zh[key] || key;
  }

  function showToast(msg) {
    const el = $('#toast');
    if (!el) return;
    el.textContent = msg;
    el.classList.add('show');
    clearTimeout(el._timer);
    el._timer = setTimeout(() => el.classList.remove('show'), 2200);
  }

  function applyLang() {
    document.documentElement.lang = lang === 'zh' ? 'zh-CN' : 'en';
    $$('[data-i18n]').forEach((el) => {
      const key = el.getAttribute('data-i18n');
      if (key) el.textContent = t(key);
    });
    $$('.lang-btn').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.lang === lang);
    });
    const input = $('#pd-search');
    if (input) {
      input.placeholder =
        mode === 'action' ? t('search_placeholder_action') : t('search_placeholder_prompt');
    }
    renderGallery();
    renderPanel();
  }

  function getFilteredItems() {
    const src = mode === 'action' ? DEMO_ACTIONS : DEMO_PROMPTS;
    const q = query.trim().toLowerCase();
    if (!q) return src;
    return src.filter((item) => {
      const hay = `${item.title.zh} ${item.title.en} ${item.sub} ${item.content.zh} ${item.content.en}`.toLowerCase();
      return hay.includes(q);
    });
  }

  function formatWithPlaceholders(text) {
    return text
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/(\{\{[^}]+\}\}|\{selection\})/g, '<span class="pd-placeholder-tok">$1</span>');
  }

  function stopStream() {
    if (streamTimer) {
      clearInterval(streamTimer);
      streamTimer = null;
    }
    const box = $('#pd-stream');
    if (box) box.classList.remove('show');
  }

  function renderPanel() {
    const panel = $('#pd-panel');
    const shot = $('#pd-real-shot');
    if (mode === 'shot') {
      panel.classList.add('hidden');
      shot.classList.add('show');
      return;
    }
    panel.classList.remove('hidden');
    shot.classList.remove('show');

    const selPill = $('#pd-selection-pill');
    selPill.classList.toggle('show', mode === 'action');

    const items = getFilteredItems();
    if (selectedIdx >= items.length) selectedIdx = 0;

    const listEl = $('#pd-list');
    listEl.innerHTML = '';

    items.forEach((item, idx) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = `pd-row${mode === 'action' ? ' action-row' : ''}${idx === selectedIdx ? ' selected' : ''}`;
      btn.innerHTML = `
        <div class="pd-row-top">
          <span class="pd-row-idx">${idx + 1}</span>
          <span class="pd-dot" style="background:${item.color}"></span>
          <span class="pd-row-title">${item.title[lang]}</span>
          ${item.badge ? `<span class="pd-row-badge">${item.badge}</span>` : ''}
        </div>
        <div class="pd-row-sub">${item.sub}</div>
      `;
      btn.addEventListener('click', () => {
        selectedIdx = idx;
        stopStream();
        renderPanel();
      });
      listEl.appendChild(btn);
    });

    const countEl = $('#pd-count');
    if (countEl) {
      countEl.textContent = lang === 'zh' ? `${items.length} 条` : `${items.length} items`;
    }

    const active = items[selectedIdx];
    const catEl = $('#pd-preview-cat');
    const titleEl = $('#pd-preview-title');
    const cardEl = $('#pd-preview-card');
    const primaryBtn = $('#pd-primary-act');

    if (!active) {
      catEl.textContent = '';
      titleEl.textContent = lang === 'zh' ? '没有匹配的条目' : 'No matching items';
      cardEl.textContent = lang === 'zh' ? '试试清空搜索词，或输入 review / pr / 润色' : 'Try clearing the query, or type review / pr / polish';
      return;
    }

    catEl.innerHTML = `<span class="pd-dot" style="background:${active.color}"></span> ${active.cat[lang]}`;
    titleEl.textContent = active.title[lang];
    cardEl.innerHTML = formatWithPlaceholders(active.content[lang]);

    if (mode === 'action') {
      primaryBtn.className = 'pd-btn pd-btn-plum';
      primaryBtn.textContent = t('btn_run_action');
    } else {
      primaryBtn.className = 'pd-btn pd-btn-primary';
      primaryBtn.textContent = t('btn_paste');
    }
  }

  function triggerPrimaryAction() {
    const items = getFilteredItems();
    const active = items[selectedIdx];
    if (!active) return;

    if (mode === 'prompt') {
      showToast(t('toast_pasted'));
      return;
    }

    // Stream simulation for action mode
    stopStream();
    const box = $('#pd-stream');
    const metaEl = $('#pd-stream-meta');
    const textEl = $('#pd-stream-text');
    const full = active.stream[lang];
    metaEl.textContent = active.meta[lang];
    textEl.textContent = '';
    box.classList.add('show');

    let i = 0;
    streamTimer = setInterval(() => {
      i += 2;
      textEl.textContent = full.slice(0, i);
      if (i >= full.length) {
        clearInterval(streamTimer);
        streamTimer = null;
      }
    }, 18);
  }

  function renderGallery() {
    const s = SCREENSHOTS[activeShot];
    const img = $('#gallery-img');
    const cap = $('#gallery-caption');
    if (img) img.src = s.src;
    if (cap) cap.textContent = t(s.capKey);
    $$('.gallery-tab').forEach((tab, idx) => {
      tab.classList.toggle('active', idx === activeShot);
    });
  }

  // Bind UI events
  $$('.lang-btn').forEach((btn) => {
    btn.addEventListener('click', () => {
      lang = btn.dataset.lang;
      localStorage.setItem('pd_lang', lang);
      stopStream();
      applyLang();
    });
  });

  $$('.seg-btn').forEach((btn) => {
    btn.addEventListener('click', () => {
      mode = btn.dataset.mode;
      selectedIdx = 0;
      query = '';
      const input = $('#pd-search');
      if (input) input.value = '';
      stopStream();
      $$('.seg-btn').forEach((b) => b.classList.toggle('active', b === btn));
      applyLang();
      if (mode !== 'shot' && input) input.focus({ preventScroll: true });
    });
  });

  const searchInput = $('#pd-search');
  if (searchInput) {
    searchInput.addEventListener('input', (e) => {
      query = e.target.value;
      selectedIdx = 0;
      stopStream();
      renderPanel();
    });
    searchInput.addEventListener('keydown', (e) => {
      const items = getFilteredItems();
      if (e.key === 'ArrowDown') {
        e.preventDefault();
        selectedIdx = (selectedIdx + 1) % Math.max(1, items.length);
        stopStream();
        renderPanel();
      } else if (e.key === 'ArrowUp') {
        e.preventDefault();
        selectedIdx = (selectedIdx - 1 + Math.max(1, items.length)) % Math.max(1, items.length);
        stopStream();
        renderPanel();
      } else if (e.key === 'Enter') {
        e.preventDefault();
        triggerPrimaryAction();
      } else if (e.key === 'Tab') {
        e.preventDefault();
        mode = mode === 'prompt' ? 'action' : 'prompt';
        selectedIdx = 0;
        query = '';
        searchInput.value = '';
        stopStream();
        $$('.seg-btn').forEach((b) => b.classList.toggle('active', b.dataset.mode === mode));
        applyLang();
      }
    });
  }

  const primaryActBtn = $('#pd-primary-act');
  if (primaryActBtn) primaryActBtn.addEventListener('click', triggerPrimaryAction);

  const copyActBtn = $('#pd-copy-act');
  if (copyActBtn) {
    copyActBtn.addEventListener('click', () => {
      const active = getFilteredItems()[selectedIdx];
      if (!active) return;
      navigator.clipboard?.writeText(active.content[lang]).catch(() => {});
      showToast(t('toast_copied'));
    });
  }

  $$('.gallery-tab').forEach((tab, idx) => {
    tab.addEventListener('click', () => {
      activeShot = idx;
      renderGallery();
    });
  });

  $$('[data-copy]').forEach((btn) => {
    btn.addEventListener('click', () => {
      const targetId = btn.getAttribute('data-copy');
      const source = document.getElementById(targetId);
      const text = source ? source.textContent.trim() : '';
      if (!text) return;
      navigator.clipboard?.writeText(text).catch(() => {});
      const prev = btn.textContent;
      btn.textContent = t('copied');
      showToast(t('toast_copied'));
      setTimeout(() => {
        btn.textContent = prev;
      }, 1500);
    });
  });

  // Best-effort live GitHub release tag update
  fetch('https://api.github.com/repos/jemry/promptdock/releases/latest')
    .then((r) => (r.ok ? r.json() : null))
    .then((data) => {
      if (data && data.tag_name) {
        $$('.js-version').forEach((el) => {
          el.textContent = data.tag_name;
        });
      }
    })
    .catch(() => {});

  applyLang();
})();
