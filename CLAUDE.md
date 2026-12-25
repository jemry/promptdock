# PromptDock

macOS 菜单栏提示词管理器（Swift 6 / SwiftPM，macOS 15+）。⌥Space 搜索并粘贴提示词，⌥⇧Space 对选中文字调用模型。完整设计见 `docs/spec.md`，改动行为前先读对应章节，改完同步更新 spec。

## 命令

| 命令 | 作用 |
|---|---|
| `make test` | 单元测试（Swift Testing，只覆盖 PromptDockCore） |
| `make install` | 编译 → 打包 → 自签名 → 装到 `~/Applications` 并重启应用 |
| `swift scripts/make-icon.swift <out.icns>` | 生成应用图标（`make app` 自动调用）。图标用代码绘制，仓库不存图片，改设计就改这个脚本 |
| `make dmg` | 发布用 dmg：通用二进制 + 临时签名（未公证，Gatekeeper 会拦，README 写了放行步骤）。版本号取最近的 git tag。推送 `v*` 标签时 `.github/workflows/release.yml` 自动打包并发 Release |
| `make lint` | 泄露检查（`scripts/check-leaks.sh`）：gitleaks 查密钥 + `.git/info/leak-denylist` 个人信息黑名单 + 禁止的文件类型。`make hooks` 后每次提交自动执行；CI 只查密钥 |
| `PROMPTDOCK_LIVE_OLLAMA_MODEL=<模型> swift test --filter LiveOllama` | 真实调用本机 Ollama 的集成测试（默认跳过） |

## 结构

| 目标 | 职责 |
|---|---|
| `PromptDockCore` | 纯逻辑：YAML 解析与写回、匹配排序、frecency、请求构造、SSE 解析、占位符。**新逻辑优先放这里并先写测试** |
| `PromptDock` | AppKit/SwiftUI 外壳：菜单栏、快捷键、面板、设置窗口、粘贴、钥匙串。没有单元测试，靠真实环境验证 |

运行时数据都不在仓库里：配置 `~/.config/promptdock/prompts.yaml`（目录可在设置里改），终端命令（可选功能，spec 第 16 节）的自定义命令与覆盖层在同目录的 `commands.yaml`，使用记录 `~/Library/Application Support/PromptDock/usage.sqlite`，收藏 `~/Library/Application Support/PromptDock/favorites.json`，最近导入标记 `~/Library/Application Support/PromptDock/recent_imports.json`，声明式空分组/空分类 `~/Library/Application Support/PromptDock/groups.json` 与 `categories.json`，日志 `~/Library/Logs/PromptDock/app.log`，API Key 存在钥匙串（service `local.jemry.promptdock`）。

## 踩过的坑（改相关代码前必读）

| 坑 | 规则 |
|---|---|
| 自签名证书没有 Team ID，每次重新编译后钥匙串都把新版本当成另一个程序，读取 Key 时会弹授权框 | 菜单、面板、设置窗口只能用 `KeychainStore.hasAPIKey`（只查是否存在，不弹框）；`readAPIKey` 只在真正发请求时调用。菜单展开时弹出的授权框无法输入密码 |
| 辅助功能（TCC）授权跟着证书走 | 必须用 `make install` 签名，否则每次编译都要重新授权 |
| accessory 应用默认没有编辑菜单，输入框里 ⌘V/⌘C/⌘A 不生效 | `MainMenu.install()` 不能删 |
| `Settings` 和 SwiftUI 的同名类型冲突；`PromptDockCore` 模块里又有一个同名枚举，没法用模块名限定 | 导入了 SwiftUI 的文件里改用 `AppSettings` 别名 |
| 写回 YAML 会丢注释 | 一律走 `ConfigWriter.update(from:to:)`：只重写有变化的顶层段，写前重新解析做自检，并检测外部修改冲突；写入前备份成 `.bak`；配置文件是软链接时写到链接指向的真实文件 |
| Yams 序列化：列表项顶格；`|+` 结尾会附加 `...`；末尾多个换行用 `|+` 会吞掉段与段之间的空行 | 这些在 `ConfigWriter.serialize` 里都已处理，改动时跑 `ConfigWriterTests` 的往返用例 |
| NSHostingView 把透明标题栏算作安全区，顶部会露出一条白边 | 面板设置了 `safeAreaRegions = []` |
| 设置页「终端命令与看板」顶栏是单行不折行的 HStack，设置窗口最小宽度 880pt；PR #4 加的「⚙ 自定义路径」文字按钮把这一行撑出窗口，左右两侧被裁切（2026-12-12 截图发现） | 往这条顶栏加控件前先算宽度，放不下就用图标加悬停提示（`.help`）；改完在 880 宽度下截图确认两侧不裁切 |
| 终端没有辅助功能权限，没法模拟点击或按键 | 用 URL scheme 打开界面后截图验证：`open "promptdock://panel"`、`open "promptdock://actions"`（动作面板，会先读前台应用选区）、`open "promptdock://settings?tab=general|providers|prompts"`（提示词页加 `&id=<条目id>` 选中指定条目），再用 `CGWindowListCopyWindowInfo` 找窗口号，`screencapture -l <id>` 截图 |
| Ollama 的 OpenAI 兼容接口里 `think: false` 不生效 | 关闭思考要用 `extra_body: {reasoning_effort: none}`；DeepSeek 用 `{thinking: {type: disabled}}` |
| SwiftUI 输入框获得焦点时会把同样的值写回绑定，`query` 的 didSet 无条件重排会把选中项冲回第 1 条（外部入口 `run=` 预选失效，2026-12-07 实测） | `PanelModel.query` 只在值变化时重排；需要强制刷新就显式调 `recompute()` |
| qwen3.8 在关闭思考（`reasoning_effort: none`）时偶尔把思考内容漏进正文：同一段 JSON 输出两遍，中间夹 `</think>`（2026-12-07 实测） | 解析模型的结构化输出用 `ScheduleDraftParser.firstJSONObject`：先截掉 `</think>` 之前的内容，再按括号配对取第一个能解析的对象 |
| SwiftUI 会在拆掉子视图之前再读一次它的 Binding：确认卡的绑定里强制解包 `model.scheduleDraft!`，面板复位清空草稿时直接崩溃（2026-12-07，崩溃报告 `~/Library/Logs/DiagnosticReports/PromptDock-*.ips`） | 自定义 `Binding` 的 get 里不能强制解包会被清空的状态，退回渲染时的快照；排查闪退先看 DiagnosticReports |
| 面板失焦后一律等 0.3s 再判断，最常见的一种点走每次都要等满：面板不抢激活状态，点回原应用时没有任何应用被激活，鼠标才是唯一信号（2026-12-22 用户反馈点走不干脆） | `ClipboardToolFocus.immediateCloseReason`：工具没运行直接关；面板打开后 0.2s 内鼠标在面板外按下过（`NSEvent.pressedMouseButtons` + 全局鼠标监听）或别的应用刚激活也直接关（打开前的外部激活不计入，避免刚切应用→⌥Space→⇧⌘V 误关）；都不满足才走 0.3s 后看 Paste 窗口。失焦路径上不要做耗时查询（现查运行中的应用要 6–8ms），用启动/退出通知维护 pid 缓存 |
| 日历/提醒事项授权框会抢焦点，面板失焦即关闭会丢掉确认卡 | 申请权限期间设 `panel.suspendAutoHide = true`，结束后 `panel.refocus()`。授权同样跟着签名走，必须 `make install` |
| CLT 升级后 `make test` 报 `no such module 'Testing'` 或 `lib_TestingInterop.dylib` 加载失败：CLT 把 Swift Testing 拆到了非常规路径，rpath 没盖到（2026-12-03 实测） | 用下面的命令跑，或装完整 Xcode 后 `xcode-select -s`：`F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks; L=/Library/Developer/CommandLineTools/Library/Developer/usr/lib; SDKROOT="$(xcrun --show-sdk-path)" DYLD_LIBRARY_PATH="$F:$L" swift test -Xswiftc -F -Xswiftc "$F" -Xlinker -F -Xlinker "$F" -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$L"` |
| 终端命令的覆盖层（`commands.yaml` 的 `overrides`）曾把 Paste 凭据明文写进配置目录（PR #3 审查，2026-12-09） | Paste 条目的覆盖层只允许 title、category、keywords、hidden、sensitive，`applyOverride` 对 Paste 条目忽略 `cmd`；设置页只写本次改动的字段（`CommandOverride.updated`） |
| `commands.yaml` 解析失败曾静默回落到内置示例，下次保存覆盖用户文件 | 一律走 `CommandStoreFile.apply/update`：基于磁盘当前内容增量修改，格式错误拒绝写入，写前备份 `.bak`；内置示例只在内存中显示 |
| ⌘E 曾按命令文本判断是否拦截，填参后文本变了就绕过；还会附带目录里其他条目的说明 | 外发判断按条目来源（`CommandAIService.planExplain(item:resolvedText:)`），只发送选中那一条命令的文本；⌘K 只发搜索框文字 |
| 读取 Paste 数据库：系统授权框被关掉后不会再弹，`tccutil reset SystemPolicyAppData local.jemry.promptdock` 后也不弹；终端能读不代表 App 能读（2026-12-10 实测） | 只能让用户手动给完全磁盘访问权限（设置页提示条有按钮）；Paste 字段开头有 1 字节版本号 0x01，剪贴板数据是 `dataByType` 格式，排查只看结构（键名、长度），不输出收藏内容 |
| SwiftUI 的 `onDrag` 没有拖拽结束回调：在列表外（编辑区、窗口外）松手时 `performDrop` 不触发，界面顺序已变但没写盘（PR #5 审查，2026-12-14） | 拖拽开始时调 `SettingsModel.watchDragEnd()`：轮询鼠标左键，松开即调 `finish*Drag`（幂等）；Timer 必须加到 `.common` 模式，拖拽期间主线程跑在 eventTracking 模式 |
| Paste（⇧⌘V）在 Paste 里按 ↩ 自动粘贴，⌘V 落进宿主而不是面板：面板不激活应用，Paste 记下的原应用是宿主；Paste 有时激活自己、有时不激活（后者收不到任何激活通知）。12-07 的「关闭后抢回焦点让 ⌘V 落进面板」两种情况下都和宿主抢焦点，不稳定（2026-12-15 实测） | 面板只负责「Paste 打开时不关、关闭后拿回焦点」（`ClipboardToolFocus`，按屏幕上有无 Paste 窗口判断）；用法是 Paste 里 ⌘C、面板里 ⌘V。若要让 ↩ 直接粘进面板，只能让 PromptDock 成为前台应用，代价是 `PasteService` 粘贴回宿主多一次应用切换（80ms 等待可能不够），改前先评估 |
| 判断光标在输入框第几行：TextKit 2 只给可见区域排版，`firstRect(forCharacterRange:)` 对滚出可见区的字符返回 0（2026-12-15 实测，5 行封顶后首行滚出即失效） | 用 `textLayoutManager.enumerateTextLayoutFragments(options: [.ensuresLayout, .ensuresExtraLineFragment])` 取全文视觉行起点，交给 `CaretLineRouting` 按字符偏移判断，不用屏幕坐标 |
| 脚本动作的超时靠 `JSContextGroupSetExecutionTimeLimit`：它在 JavaScriptCore 里导出，但不在公开头文件中，在 `ScriptAction.swift` 里用 `@_silgen_name` 声明（2026-12-15） | 系统或 SDK 升级后先跑 `swift test --filter ScriptRunnerTests`，重点看两个死循环超时用例；失效时脚本死循环会卡住后台线程，面板只能 Esc 关闭 |
| 终端命令功能关闭时，面板行为必须与引入前一致（⇥ 切分组、⇧↩ 等同 ↩、⌘K/⌘E 放行） | 改面板按键或顶层页时，两种状态都要验证；装配器 `CommandCatalogAssembler` 在关闭时不调用任何读取器（有单元测试） |

## 约定

- 流程：先写 spec，再 TDD，然后在真实环境验证并截图，用户实测通过后用 `--no-ff` 合并。一个功能一个分支（`feat/*`）。
- 这是公开仓库。提交被泄露检查拦下时先确认内容，不要随手 `--no-verify`；需要新增个人敏感词就写进 `.git/info/leak-denylist`，不要写进任何被跟踪的文件。
- 截图里可能有用户的工作内容，只放在临时目录，不进仓库。唯一例外是 README 用的 `docs/screenshots/*.png`（泄露检查已放行）：截取前先备份用户配置、换成 `Resources/prompts.example.yaml`，截完恢复并核对校验和。用户自己的提示词也不进仓库，`Resources/prompts.example.yaml` 只放通用示例。
- 日志不记录选中文本、模型输出和 Key，只记字数、耗时、stop_reason。
- 改用户的 `~/.config/promptdock/prompts.yaml` 之前，先备份。
