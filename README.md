<h1 align="center">PromptDock</h1>

<p align="center">
  A native macOS menu bar prompt manager &amp; selection AI action deck.<br/>
  Press <strong>⌥Space</strong> in any input field to search and paste prompts at your cursor. Select text and press <strong>⌥⇧Space</strong> to rewrite, translate, schedule, save prompts, or run 0ms local JS scripts.
</p>

<p align="center">
  <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a> · <a href="https://promptdock.org">Website</a> · <a href="https://github.com/jemry/promptdock/releases/latest">Download</a>
</p>

<p align="center"><img src="docs/screenshots/prompt-panel.png" width="780" alt="Prompt Panel: search results on the left, live preview on the right"></p>

## Features

- **Instant Search & Muscle Memory**: Before typing, items appear in your exact configured order (`⌘1`–`⌘0` for blind selection). Typing fuzzy-matches titles, keywords, tags, and content—including Chinese pinyin & initials (`pcwt` → 排查问题)—ranked with frecency.
- **Inline Editing**: Add prompts via `⊕` in the panel footer or right-click any row to edit/delete. Saves write straight to YAML and take effect immediately.
- **✨ Smart Import & Library Management**: Select one or more prompts anywhere and trigger the built-in **"Save as Prompt"** action (`output: save_prompt`) via **⌥⇧Space**. Opens a 0ms direct confirmation sheet (`⌘↩` to save offline without waiting on a model); click **"✨ AI Organize / Split"** on demand to split multi-prompt articles or `.md`/`.txt` files, auto-categorize, detect actions, and review with honest local Diff & duplicate detection. The Settings sidebar supports Grouped / Flat views, sorting by manual order / `created_at` / `updated_at` / title, one-click "New Imports" filtering, and universal multi-select batch regrouping & deletion.
- **✨ AI Assist**: Extract search keywords automatically from prompt content; run any prompt directly against clipboard text with inline streaming output.
- **Smart Placeholders**: Write `{{days}}` in a prompt—after pasting, the cursor jumps to the first placeholder and selects it so you can type immediately. Dynamic variables like `{{now|yyyy-MM-dd}}` expand automatically.
- **Selection Actions (`⌥⇧Space`)**: Polish, translate, summarize, explain, and more with streaming output. Press `↩` to replace the selection in place, `⌘↩` to copy, or `←` to return to the action list and rerun another action on the same text.
- **TTS Readout**: Listen to selected text in the Action Panel or model output on the Result view (`🔊` / `⏹`). Short English phrases display IPA phonetics and concise definitions inline.
- **Vocabulary Archiving**: Click `⭐` on the Result view to distill explanations into concise Markdown notes with automatic deduplication. Defaults to your active Obsidian vault's vocabulary folder (falls back to `~/Documents/PromptDock/词汇表`), with configurable folder and split mode (none / monthly / daily).
- **One-Line Calendar & Reminders**: Select natural-language text (e.g. *"Sync with Alex tomorrow 3pm"*) or type it directly; the model parses it into a structured confirmation card—hit `⇥` to toggle Event / Reminder, `↩` to save to macOS Calendar or Reminders, and `⌘Z` to undo. Set `output: schedule` (works great with local models).
- **Zero-LLM Actions**: Set `output: copy_raw` to copy selected text directly or `output: obsidian_clip` to append straight to your Obsidian clippings folder without touching any LLM. Use **"📑 Save to Notes"** on the Result view to archive both the original selection and model output (split by topic / month / day / single file).
- **Local JS Script Actions (0ms)**: Deterministic transforms (strip line breaks, extract URLs, format text) run in a sandboxed JavaScriptCore runtime locally with zero network calls and no file access. Describe what you need in one sentence and click **"✨ Generate Script"** to draft and test-run it.
- **Terminal Commands (Optional, Off by Default)**: Enable in Settings to add a **Terminal Commands** tab—search commands, fill parameters, and paste into the terminal (without auto-executing). Optionally scans `~/.zshrc`, `~/scripts`, and Paste pinboards; `⌘K` generates commands, `⌘E` explains them safely. See [Terminal Commands](#terminal-commands-optional).
- **Multi-Provider LLM Support**: Supports both Anthropic and OpenAI-compatible APIs (Claude, DeepSeek, local Ollama, GLM, etc.). Each action can override provider, model, and reasoning effort.
- **Call History**: Set `keep_history: true` to store the last 200 action inputs & outputs locally in SQLite for quick inspection and copying from the menu bar.
- **Restrained Native Design**: Built in 99.5% native Swift (AppKit + SwiftUI) with a low-saturation pine-green accent and a crisp frosted-glass panel that stays legible over any wallpaper.
- **Plain-Text YAML & Keychain Security**: Everything lives in a single hot-reloading YAML file (easy to version with Git). API keys are stored exclusively in macOS Keychain—never written to config files or logs.

### Settings Window

| General | Model Providers | Prompts & Actions |
|---|---|---|
| <img src="docs/screenshots/settings-general.png" alt="General Settings: hotkeys, paste, models, network"> | <img src="docs/screenshots/settings-providers.png" alt="Model Providers: protocol, base URL, model, API Key"> | <img src="docs/screenshots/settings-prompts.png" alt="Prompts & Actions: grouped/flat list, smart import, editor"> |

## Installation

Requires **macOS 15 or newer** (Universal binary for Apple Silicon & Intel).

1. Download `PromptDock-x.y.z.dmg` from [GitHub Releases](https://github.com/jemry/promptdock/releases/latest), open it, and drag **PromptDock** into **Applications**.
2. **First Launch**: PromptDock is open-source and not notarized with a paid Apple Developer account, so macOS Gatekeeper will block the first launch. Allow it via either method:
   - **System Settings → Privacy & Security** → scroll to the bottom → click **Open Anyway** next to PromptDock
   - Or run in Terminal:
     ```sh
     xattr -dr com.apple.quarantine /Applications/PromptDock.app
     ```
3. Grant **Accessibility** permission when prompted (required for pasting and reading selected text).
4. Press **⌥Space** to try it out. Before using LLM selection actions, add an API key in **Menu Bar → Settings… → Model Providers**.

> **Upgrade Note**: Because each release build has a different ad-hoc signature, macOS requires re-granting Accessibility permission after upgrading. Remove the old PromptDock entry in **System Settings → Privacy & Security → Accessibility**, then add the new one.

## Build from Source

Requires the **Swift 6** toolchain (Xcode or Command Line Tools).

### 1. Create a Local Signing Certificate (One-Time)

macOS binds Accessibility permissions to the app's code signature. Using a fixed self-signed certificate keeps your permissions intact across rebuilds.

1. Open **Keychain Access** → **Keychain Access → Certificate Assistant → Create a Certificate…**
2. Name: `PromptDock Dev`, Identity Type: **Self Signed Root**, Certificate Type: **Code Signing**.
3. Verify in Terminal with `security find-identity -p codesigning` (omit `-v`)—seeing `"PromptDock Dev" (CSSMERR_TP_NOT_TRUSTED)` is expected and works fine locally.

If you prefer ad-hoc signing without creating a certificate, run `make install SIGN_ID=-` (you will need to re-grant Accessibility after each rebuild).

### 2. Build & Install

```sh
git clone https://github.com/jemry/promptdock.git
cd promptdock
make install      # build, sign, install to ~/Applications, and launch
```

After first launch:

1. Grant **Accessibility** permission (**System Settings → Privacy & Security → Accessibility**).
2. Look for the PromptDock icon in your menu bar and press **⌥Space**.
3. Open **Menu Bar → Settings… → Model Providers** to add an API key (only needed for LLM actions).

## Usage

| Shortcut / Entry | Action |
|---|---|
| `⌥Space` | **Prompt Panel**: Search by title/keywords/tags/content (plus pinyin initials). `↑`/`↓` to navigate, `↩` to paste, `⌘↩` to copy, `1`–`9`/`0` for direct selection, double-click to paste, `Esc` to close. |
| `⌥⇧Space` | **Action Panel**: Select text first, then trigger. Pick an action and press `↩` to stream; `↩` replaces the original text, `⌘↩` copies. If no text is selected, type directly into the input box (`⌥↩` for newline). |
| `⌥⇧Space` → Save as Prompt | Built-in action (`output: save_prompt`) to save one or more selected prompts into your library. Opens a 0ms direct confirmation sheet (`⌘↩` to save offline); click **✨ AI Organize / Split** when you want multi-prompt splitting, keyword extraction, auto-categorization, and honest local Diff with one-click restore. |
| Footer `⊕` / Right-click | Add a prompt inline (`⌘↩` to save); right-click any row to edit or delete. |
| `✨` next to Keywords | Auto-extract search keywords from the prompt body using your default model. |
| Row `✨` button | Send clipboard text + that prompt directly to the model with inline streaming (`↩` to copy). Displays a 40-char preview before sending; disabled if the clipboard has no text. |
| `←` | Return to the action list during or after generation (cancels in-flight request while keeping your selection so you can run another action). |
| `🔊` | Read selected text (Action Panel) or model output (Result view) aloud; click `⏹` to stop (also stops on close). Displays IPA phonetics and brief definitions for short English phrases. |
| `⭐` | Save explanation to your Markdown vocabulary notes (distilled & deduplicated, newest on top). |
| Menu Bar → Settings… | Configure general preferences (including Launch at Login), model providers, terminal commands, and prompts/actions with drag, `↑`/`↓`, and pin-to-top reordering. |
| Settings → Prompts & Actions | Click `✨` in the toolbar to paste articles or import `.md`/`.txt` files; toggle **Grouped / Flat** views, sort by manual order / created time / updated time / title, filter **✨ New Imports**, and use `☑` multi-select for batch regrouping or deletion. Deleted "Save as Prompt"? Re-add it from the `＋` menu. |
| Menu Bar → New Schedule… | Opens the Action Panel in input mode with the schedule action preselected; press `↩` to parse, `⇥` to toggle Event/Reminder, `↩` to save, `⌘Z` to undo. |
| Menu Bar → History… | Browse, copy, or clear the last 200 action calls (when `keep_history: true` is enabled). |
| Menu Bar → Default Provider | Switch the default LLM provider on the fly. |
| `open promptdock://panel` | Open the panel from scripts, Raycast, Alfred, or Shortcuts. |

### Terminal Commands (Optional)

Disabled by default. Enable in **Settings → General → Terminal Commands**. When off, panel tabs and shortcuts remain untouched.

| Option | Behavior |
|---|---|
| Enable Terminal Commands | Adds **Commands / Actions / Prompts** tabs (`⇥` switches tabs; configurable default tab on `⌥Space`). Includes 5 built-in troubleshooting commands and supports custom entries. |
| Scan `~/.zshrc` | Read-only scan of shell aliases and functions (`export` and variable assignments are ignored). Additional shell files (e.g. `~/.zsh/aliases.zsh`) can be added in Settings. |
| Scan `~/scripts`, `~/.local/bin` | Lists executable scripts using file header comments or directory `README.md` entries. Supports custom directories. |
| Read Paste Pinboards | Read-only access to Paste.app's local database (kept in memory only; may require Full Disk Access). |
| `⌘K` AI Command Generation | Sends the search query to your model to suggest 1–3 candidate commands. |
| Direct Commands Hotkey | Optional dedicated shortcut (blank = disabled). |

Shell configs, `commands.yaml`, and script folders auto-rescan on changes (click **Rescan** in Settings if you only edited script header comments).

| Shortcut (Commands Tab) | Action |
|---|---|
| `↩` | Paste into the frontmost terminal **without pressing Enter**; copies if the frontmost app isn't a terminal. Multi-line commands always copy. |
| `⇧↩` | Force paste into terminal. |
| `⌘↩` | Copy command. |
| `⌘E` | Explain selected command. Paste items, detected credentials, and `.zshrc` aliases/functions are explained locally and never sent to any LLM. |
| `⌘K` | Generate commands from the search box description. |

Custom commands and overrides live in `commands.yaml` next to `prompts.yaml` (supporting `title`, `category`, `keywords`, `hidden`, `sensitive`, and cross-source `order`). Marking an item `sensitive: true` (or checking **🔒 Sensitive** in Settings) strips arguments, blocks `⌘E` outbound requests, masks subtitles, and excludes the body from search while leaving Paste originals untouched.

## Configuration

Your library lives at `~/.config/promptdock/prompts.yaml` and is initialized with examples on first launch (see [`Resources/prompts.example.yaml`](Resources/prompts.example.yaml)). Edit it in Settings, edit it directly in any editor, or symlink it into your Git dotfiles repo—changes hot-reload automatically.

```yaml
version: 1

settings:
  llm:
    provider: deepseek            # Default provider
  keep_history: true              # Optional: log last 200 action inputs/outputs in local SQLite
  commands:                       # Optional: Terminal Commands (all off by default)
    enabled: true
    scan_zshrc: true
  clip_archive:                   # Optional: "Save to Notes" folder (blank = active Obsidian vault)
    split: topic                  # topic (default) / month / day / single
  vocabulary:                     # Optional: ⭐ vocabulary archive
    dir: ~/Notes/Vocabulary       # Blank = active Obsidian vault, else ~/Documents/PromptDock/词汇表
    split: month                  # none / month (default) / day
  providers:
    deepseek:
      protocol: openai            # openai or anthropic
      base_url: https://api.deepseek.com
      model: deepseek-flash
    ollama:                       # Local model, no API key required
      protocol: openai
      base_url: http://localhost:11434/v1
      model: qwen3

prompts:
  # Snippet: select via ⌥Space to paste
  - id: slow-pr
    title: Slow PR Analysis
    keywords: [pr, perf]
    content: |
      Analyze the slowest PRs from the last {{7}} days and suggest concrete optimizations.

  # Action: select text and press ⌥⇧Space; {selection} is replaced with selected text
  - id: to-english
    title: Translate to English
    type: action
    keywords: [translate, en]
    provider: ollama              # Optional per-action override
    output: replace               # replace / copy / show / schedule / save_prompt / copy_raw / obsidian_clip
    content: |
      Translate the text below into natural, idiomatic English:
      {selection}

  # Default import action: save single or multiple selected prompts (0ms direct confirm, AI split on demand)
  - id: save-as-prompt
    title: Save as Prompt
    type: action
    keywords: [save, prompt, import]
    output: save_prompt
    content: |
      Organize and save the selected text as prompt(s) (split into multiple items if needed):
```

> **Timestamps**: Items created, imported, or edited in the app automatically record optional `created_at` and `updated_at` UTC ISO-8601 timestamps for time-based sorting in Settings. Hand-written YAML entries can omit them.

See [`docs/spec.md`](docs/spec.md) for the complete schema reference.

## Permissions & Privacy

- **Accessibility**: Used only to simulate `⌘V` pasting, read selected text (`⌘C` fallback when needed), and position the cursor on placeholders.
- **Network**: Prompt search, pasting, default "Save as Prompt" confirmation, local JS scripts, and Obsidian clipping are **100% offline**. Network requests occur only when you invoke an AI action (sending the selection + action prompt to your configured provider) or explicitly click **"✨ AI Organize / Split"** (sending only the pasted/selected text and existing group/category names—never your existing prompt bodies). With Terminal Commands enabled, `⌘K` sends only the search query and `⌘E` sends only the selected command (Paste items, credentials, and `.zshrc` aliases/functions are never sent).
- **API Keys**: Stored exclusively in macOS Keychain. Plaintext non-local `http://` endpoints are rejected before sending any key.
- **Clipboard**: Temporarily used for pasting with macOS transient pasteboard markers (ignored by clipboard managers), then restored to your original clipboard content automatically.
- **Local Data**: Usage statistics live in `~/Library/Application Support/PromptDock/usage.sqlite` (IDs, timestamps, paste/copy mode only; 180-day retention), recent import badges in `recent_imports.json` (IDs only), and logs in `~/Library/Logs/PromptDock/app.log` (no text content or keys). Paste pinboards are read in memory only. Call history is off by default; when enabled (`keep_history: true`), the last 200 calls are stored locally in `history.sqlite`.

## Known Limitations

- macOS blocks global hotkeys and simulated paste inside Secure Input fields (such as password inputs).
- Placeholder selection relies on simulated arrow keys; editors with aggressive auto-indentation or single-line inputs that strip newlines may shift cursor positioning.
- Apps that do not expose selected text via Accessibility APIs fall back to simulated `⌘C` (in editors like VS Code, `⌘C` with no selection copies the current line).

## Development

```sh
make test         # Run unit tests (Swift Testing)
make install      # Build, sign, and install to ~/Applications
make hooks        # Enable pre-commit leak checks (run once per clone; requires brew install gitleaks)
make dmg          # Build release universal DMG (ad-hoc signed)
make lint         # Run leak checks: secrets, personal denylist, forbidden file types
```

To cut a release, push a version tag (`git tag v0.2.0 && git push origin v0.2.0`)—GitHub Actions builds the universal DMG and publishes the Release automatically.

Architecture: `PromptDockCore` contains all pure logic (YAML parsing/writing, matching, frecency, request building, SSE parsing, placeholders, smart import) with full unit test coverage; `PromptDock` is the AppKit/SwiftUI shell. Full design docs live in [`docs/spec.md`](docs/spec.md).

## License

[MIT](LICENSE)
