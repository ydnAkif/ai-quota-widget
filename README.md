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

- **5 AI Services in One Glance:** Codex, Claude, Kimi, Gemini, and GitHub Copilot (toggleable individually).
- **Interactive Native macOS Desktop Widget (`WidgetKit` + `AppIntents`):**
  - **Small & Medium** sizes with progress bars, percentage indicators, reset countdowns, and secondary window badges (`7d`, `Mo`, or Copilot request counts like `162/1500`).
  - **Instant `↻` Refresh Button** right inside the widget header — bypasses background `chronod` throttling on click.
  - **Right-Click "Edit Widget" Settings:** Configure **Language** (`Türkçe` / `English`), **Appearance** (`System` / `Light` / `Dark`), **Menu Bar Visibility** (including pure Widget-only mode!), and **Visible Services** directly from the widget.
  - **True Desktop Light & Dark Palettes:** Uses explicit full-color palettes that stay crisp even when macOS Desktop strips semantic `colorScheme` overrides, while automatically adapting to macOS accented/monochrome desktop mode.
  - Automatically dims when data is older than **15 minutes**.
- **Real-Time File Watcher + Smart Alerts:**
  - `FSEvents` directory watcher monitors `~/.codex/sessions` and `~/.kimi-code/credentials` so active CLI sessions update the widget within seconds without waiting for the 5-minute poll.
  - Optional **Quota Alerts** (`UNUserNotificationCenter`) notify you once when a service crosses **90%** or when a depleted quota window resets.
  - Retains recent valid readings across momentary Wi-Fi blips instead of flashing `no data`.
- **Optional Menu Bar or Pure Widget-Only Mode (`LSUIElement`):**
  - Hide the menu bar icon anytime (from the menu bar or **Edit Widget**) to run 100% invisibly in the background; re-open `/Applications/QuotaMonitor.app` from Spotlight/Finder whenever you want the menu bar icon back.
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

### Option A: One-Line Install

```bash
curl -fsSL https://raw.githubusercontent.com/ydnAkif/ai-quota-widget/main/scripts/install-remote.sh | bash
```

### Option B: Clone & Build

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
- **Etkileşimli Widget & Ayarlar:** Widget sağ üstündeki **`↻`** butonuyla anında yenileyebilir, widget'a sağ tıklayıp **Widget'ı Düzenle (Edit Widget)** menüsünden **Dil** (`Türkçe` / `English`), **Görünüm** (`Sistem` / `Açık` / `Koyu`), **Menü Çubuğu İkonu** (tamamen gizleyip sadece widget olarak çalıştırma dahil) ve **Gösterilecek Servisler** ayarlarını değiştirebilirsiniz.
- **Anlık İzleme ve Bildirimler:** `FSEvents` ile `~/.codex/sessions` ve `~/.kimi-code` değişimlerini anında yakalar; kota **%90**'ı aştığında veya sıfırlandığında isteğe bağlı bildirim gönderir.
- **Güvenlik:** Token'lar loglanmaz, `quota.json` dosyasına yazılmaz ve yalnızca kendi resmi servis uç noktalarına gönderilir.

## License

[MIT](LICENSE)
