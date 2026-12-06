<p align="center">
  <img src="docs/app-icon.png" width="128" height="128" alt="AI Quota Monitor App Icon" />
</p>

<h1 align="center">AI Quota Monitor (macOS WidgetKit)</h1>

<p align="center">
  A lightweight native macOS desktop widget and menu bar daemon that tracks real-time quota usage and reset countdowns across <strong>Codex</strong>, <strong>Claude</strong>, <strong>Kimi</strong>, <strong>Gemini</strong>, and <strong>GitHub Copilot</strong>.
</p>

<p align="center">
  <em>Türkçe &amp; English UI · Native WidgetKit (Small &amp; Medium) · Zero third-party dependencies · Privacy-first</em>
</p>

---

## Features

- **5 AI Services in One Glance:** Codex, Claude, Kimi, Gemini, and GitHub Copilot.
- **Native macOS Desktop Widget (`WidgetKit`):**
  - **Small & Medium** sizes with progress bars, percentage indicators, reset countdowns, and secondary window badges (`7d`, `Mo`, or Copilot request counts like `162/1500`).
  - Automatically dims when data is older than **15 minutes** so stale snapshots are immediately recognizable.
- **Unobtrusive Background Host App (`LSUIElement`):**
  - No Dock icon; lives quietly in the menu bar with **Refresh Now**, **Launch at Login** (`SMAppService.mainApp`), **Language** (`Türkçe` / `English`), and **Appearance** (`System` / `Light` / `Dark`) switchers.
  - Refreshes automatically every **5 minutes** and on wake from sleep.
- **Fault-Isolated Collectors:** All 5 sources are collected concurrently; if any service is unconfigured or unreachable, it shows `no data` / `veri yok` while the others keep working.
- **Privacy & Security First:** Tokens are read only from your local CLI credentials/Keychain, never logged or persisted into `quota.json`, sent using ephemeral `URLSession`s strictly to their own service endpoints.

## Architecture

Because macOS WidgetKit extensions are sandboxed and cannot read Keychain items or `~` dotfiles directly, the project splits into two targets sharing an App Group container:

```
┌──────────────────────────────────────────────────────────┐
│  QuotaMonitor.app (Host App · LSUIElement · Unsandboxed) │
│  • Collects quotas every 5 min + on wake                 │
│  • Writes atomic quota.json & settings.json              │
│  • Calls WidgetCenter.shared.reloadAllTimelines()        │
└───────────────────────────┬──────────────────────────────┘
                            │ App Group Container
                            │ (<TEAM_ID>.<BUNDLE_ID>.quota)
┌───────────────────────────▼──────────────────────────────┐
│  QuotaWidgetExtension.appex (WidgetKit · Sandboxed)      │
│  • Reads quota.json & settings.json only                 │
│  • Renders Small & Medium desktop widgets                │
│  • Auto-dims after 15 min without fresh data             │
└──────────────────────────────────────────────────────────┘
```

## Data Sources

| Service | Source | Windows Shown |
| --- | --- | --- |
| **Codex** | Latest `~/.codex/sessions/**/*.jsonl` (`rate_limits`) | 5h + Weekly (`7d`) |
| **Claude** | Keychain `"Claude Code-credentials"` → `GET https://api.anthropic.com/api/oauth/usage` | 5h + Weekly (`7d`) |
| **Kimi** | `~/.kimi-code/config.toml` & `credentials/*.json` → `GET <base_url>/usages` (with automatic OAuth `refresh_token` rotation) | 5h + Weekly/Monthly |
| **Gemini** | Antigravity CLI (`agy usage --json`), with fallback to `~/.gemini/oauth_creds.json` (Google Code Assist) | 5h + Weekly (`7d`) |
| **GitHub Copilot** | Keychain `"gh:github.com"` (or `~/.config/github-copilot/*.json` / `gh auth token`) → `GET https://api.github.com/copilot_internal/user` | Monthly (`premium_interactions`) |

## Requirements

- macOS 15+ (tested on macOS 27)
- Xcode with a local **Apple Development** signing certificate (even a free Personal Team certificate in Xcode → Settings → Accounts works; macOS Team-ID-prefixed App Groups do not require a Developer Portal provisioning profile)

## Quick Start (Build & Install)

```bash
git clone https://github.com/ydnAkif/ai-quota-widget.git
cd ai-quota-widget
./scripts/build-and-install.sh
```

What the script does:
1. Auto-detects your local `Apple Development` certificate Team ID and writes a gitignored `Local.xcconfig`.
2. Builds and signs `QuotaMonitor.app` (with embedded `QuotaWidgetExtension.appex`) in Release mode.
3. Installs to `/Applications/QuotaMonitor.app`, registers the WidgetKit extension with LaunchServices, and launches the app.

After installation:
1. Approve Keychain prompts (**Always Allow**) once if macOS asks for `"Claude Code-credentials"` or `"gh:github.com"`.
2. Right-click the macOS Desktop → **Edit Widgets** → search for **AI Kotaları** / **AI Quotas** → add Small or Medium.
3. Click the menu bar gauge icon to switch between **English** and **Türkçe**, toggle **Launch at Login**, or trigger a manual refresh.

### Single-Shot CLI Verification

```bash
/Applications/QuotaMonitor.app/Contents/MacOS/QuotaMonitor --once
```

---

## Türkçe Özet

Codex, Claude, Kimi, Gemini ve GitHub Copilot kullanım yüzdelerini ve sıfırlanmaya kalan sürelerini macOS masaüstünde gösteren yerel WidgetKit uygulaması.

- **Kurulum:** `./scripts/build-and-install.sh` betiği makinenizdeki `Apple Development` sertifikasını otomatik algılayıp `Local.xcconfig` oluşturur, uygulamayı `/Applications/QuotaMonitor.app` altına kurar ve başlatır.
- **Dil ve Tema:** Menü çubuğu ikonundan **Dil / Language** (`Türkçe` / `English`) ve **Görünüm / Appearance** (`Sistem` / `Açık` / `Koyu`) seçtiğinizde hem menü hem masaüstü widget'ı anında güncellenir.
- **Güvenlik:** Token'lar loglanmaz, `quota.json` dosyasına yazılmaz ve yalnızca kendi resmi servis uç noktalarına gönderilir.

## License

[MIT](LICENSE)
