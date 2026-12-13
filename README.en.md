<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/banner-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset=".github/assets/banner-light.svg">
    <img alt="Caby: select code, learn the syntax, skip what you already know" src=".github/assets/banner-light.svg" width="100%">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/4sa1ary9/Caby/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/4sa1ary9/Caby?style=flat-square&color=2E407D&label=release"></a>
  <a href="https://github.com/4sa1ary9/Caby/releases"><img alt="Downloads" src="https://img.shields.io/github/downloads/4sa1ary9/Caby/total?style=flat-square&color=2E407D"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/github/license/4sa1ary9/Caby?style=flat-square&color=2E407D"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-111111?style=flat-square&logo=apple&logoColor=white">
  <img alt="Windows 10 | 11" src="https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4?style=flat-square&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0naHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmcnIHZpZXdCb3g9JzAgMCAxNiAxNic%2BPHBhdGggZmlsbD0nd2hpdGUnIGQ9J00wIDBoNy41djcuNUgwek04LjUgMEgxNnY3LjVIOC41ek0wIDguNWg3LjVWMTZIMHpNOC41IDguNUgxNlYxNkg4LjV6Jy8%2BPC9zdmc%2B">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white">
  <img alt=".NET 10" src="https://img.shields.io/badge/.NET-10-512BD4?style=flat-square&logo=dotnet&logoColor=white">
</p>

<p align="center">
  <a href="README.md">简体中文</a> &nbsp;·&nbsp; <b>English</b> &nbsp;·&nbsp; <a href="README.ja.md">日本語</a>
</p>

<p align="center">
  <a href="#download--install">Download</a> ·
  <a href="#features">Features</a> ·
  <a href="#getting-started">Getting started</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="#privacy">Privacy</a>
</p>

---

Caby is a native desktop app that explains syntax while you read code. Select a snippet or a shell command in any app, press a shortcut, and a floating panel streams what the code does and which syntax it relies on. Topics you already know are skipped or summed up in one line; only what is new to you gets a full lesson.

It is neither an IDE plugin nor a chatbot. Caby lives in the menu bar (the system tray on Windows) and shows up only when you call it. Your learning state stays on your machine, and you choose the model.

> [!NOTE]
> The app UI is currently in Simplified Chinese. Lessons can be generated in English or other languages from Settings.

## Download & install

| Platform | Requirements | Download | Status |
| :-- | :-- | :-- | :-- |
| **macOS** | macOS 14 Sonoma or later, Apple silicon | [`Caby-macOS-arm64.zip`](https://github.com/4sa1ary9/Caby/releases/latest/download/Caby-macOS-arm64.zip) | Stable |
| **Windows** | Windows 10 1903 or later / Windows 11, x64 | [`Caby-Windows-x64.zip`](https://github.com/4sa1ary9/Caby/releases/latest/download/Caby-Windows-x64.zip) | Preview |

All versions are listed under [Releases](https://github.com/4sa1ary9/Caby/releases).

### macOS

**Command line (recommended).** Downloads Caby, unpacks it into Applications and opens it. To upgrade, quit Caby from the menu bar and run the same commands again.

```bash
curl -fL -o /tmp/Caby.zip https://github.com/4sa1ary9/Caby/releases/latest/download/Caby-macOS-arm64.zip
rm -rf /Applications/Caby.app && ditto -x -k /tmp/Caby.zip /Applications
open /Applications/Caby.app
```

**Manual download.**

1. Download `Caby-macOS-arm64.zip`, double-click to unzip it, and drag `Caby.app` into Applications.
2. Caby is not notarized by Apple yet, so the first launch shows an "unidentified developer" warning. Open **System Settings → Privacy & Security** and click **Open Anyway** near the bottom. Alternatively, run this once in Terminal:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Caby.app
   ```

Files downloaded with `curl` carry no quarantine flag, so the command-line install does not hit this warning.

### Windows (preview)

> [!NOTE]
> The Windows version matches the macOS feature set and is still being verified on real hardware. Please report problems in [Issues](https://github.com/4sa1ary9/Caby/issues).

**PowerShell (recommended).** Downloads Caby, unpacks it into `%LOCALAPPDATA%\Programs\Caby` and starts it. To upgrade, quit Caby from the tray and run the same commands again.

```powershell
$dir = "$env:LOCALAPPDATA\Programs\Caby"
Invoke-WebRequest https://github.com/4sa1ary9/Caby/releases/latest/download/Caby-Windows-x64.zip -OutFile "$env:TEMP\Caby.zip" -UseBasicParsing
Expand-Archive "$env:TEMP\Caby.zip" -DestinationPath $dir -Force
Start-Process "$dir\Caby.exe"
```

**Manual download.**

1. Download `Caby-Windows-x64.zip`, extract it to any folder and run `Caby.exe`. The other files in the archive are native libraries Caby needs; keep them in the same folder.
2. The package is not code-signed yet. If SmartScreen says "Windows protected your PC", click **More info → Run anyway**.

## Features

- **Select and learn.** Press the shortcut on selected code and get a streamed overview plus a syntax lesson for each topic. You can also type code in by hand, or capture a screenshot and let the system OCR read it. Three modes are available: logic overview, logic + syntax, and syntax only. Switching modes reuses what has already been generated.
- **Lessons at your level.** Mark any topic as *understood*, *familiar* or *mastered*. The mark decides the next lesson: a full explanation, a brief note, or nothing at all.
- **Built-in knowledge base.** 315 topics across Python, C / C++, Java, Go, Rust, TypeScript, JavaScript, Shell / Linux, Git and general programming, plus framework lists for PyTorch, Transformers / PEFT and LangChain / LangGraph. Any other language can be added from the general template.
- **Knowledge that carries over.** Built-in one-way rules such as TypeScript → JavaScript and C / C++ → Python, plus optional per-concept sync. Syntax you have mastered in one language is not taught again where another language writes it the same way.
- **Annotated code view.** The code box at the top switches between the original and a line-by-line annotated copy, links code and lesson both ways, folds and copies. Caby never writes back to your editor.
- **Follow-ups and review.** Ask a follow-up about the snippet or a single topic. Review mastered topics in the knowledge base and reset any of them at any time. Your profile, lists and progress export to and import from JSON.
- **Bring your own model.** Presets for OpenAI, Claude, DeepSeek and OpenRouter, local models through Ollama and LM Studio, and any OpenAI-compatible endpoint.

### How marks change the lesson

| Mark | Next time the topic appears |
| :-- | :-- |
| Unmarked | Full lesson, unless the topic is inherited or synced as mastered from another language; then it is skipped or shortened according to your settings |
| Understood | Full lesson |
| Familiar | Brief note |
| Mastered | Skipped, expandable on demand |

## Getting started

1. On first launch, walk through the three-step setup: your role, the languages you use, and the topics you already know. Every step can be skipped and changed later in Settings.
2. Open **Settings → Services**, pick a provider and paste your API key. Local models (Ollama, LM Studio) need no key.
3. On macOS, selection capture needs the **Accessibility** permission and screenshots need **Screen Recording**. **Settings → General → System permissions** in Caby opens the right pane for you.
4. Select code in any app and press the shortcut.

| Action | macOS | Windows |
| :-- | :-- | :-- |
| Explain selection | <kbd>⌥</kbd> <kbd>C</kbd> | <kbd>Alt</kbd> + <kbd>C</kbd> |
| Type code in | <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>C</kbd> | <kbd>Alt</kbd> + <kbd>Shift</kbd> + <kbd>C</kbd> |
| Screenshot OCR | <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>S</kbd> | <kbd>Alt</kbd> + <kbd>Shift</kbd> + <kbd>S</kbd> |

All shortcuts can be changed or cleared in Settings.

<details>
<summary><b>Permissions granted on macOS but nothing happens?</b></summary>

1. Click the Caby icon in the menu bar, open **Settings… → General**, and click **Open Settings** next to the permission in **System permissions**.
2. In **System Settings → Privacy & Security**, turn on Caby under **Accessibility** and under **Screen & System Audio Recording** (called **Screen Recording** on some macOS versions).
3. If Caby still shows as unauthorized after an update, select the old entry and click **−**. If Caby is missing from the list, click **+**, choose `/Applications/Caby.app` and turn it on.
4. After granting Screen Recording, confirm **Quit & Reopen** if macOS asks, or click **Restart Caby** in Caby's permission settings.

Always launch Caby from `/Applications/Caby.app`, so System Settings does not pick up an old copy elsewhere.

</details>

## Privacy

- No account and no cloud service. Learning state, lesson history and cache stay in a local SQLite database.
- Requests go only to the service you selected. *Read full context* is off by default; while it is off, no source outside your selection, file path or window title is sent.
- API keys are stored in the macOS Keychain or Windows DPAPI, never in logs, backups or exports.

## Build from source

Each platform lives on its own branch:

| Branch | Contents |
| :-- | :-- |
| [`main`](https://github.com/4sa1ary9/Caby/tree/main) | macOS app: Swift 6, AppKit + SwiftUI, plus the product and design docs |
| [`windows`](https://github.com/4sa1ary9/Caby/tree/windows) | Windows app: C#, .NET 10, Avalonia UI, NativeAOT for releases |

**macOS** requires Swift 6.3 or later and targets macOS 14.

```bash
git clone https://github.com/4sa1ary9/Caby.git && cd Caby
./Scripts/bundle.sh release             # writes build/Caby.app
./Scripts/bundle.sh release --install   # builds and replaces /Applications/Caby.app
```

<details>
<summary><b>Local code signing</b></summary>

The script signs with the identity in `CABY_SIGN_IDENTITY` if set, then with a local certificate named `Caby Local Dev` if one exists, and falls back to ad-hoc signing. An ad-hoc signature changes with every build, so macOS may ask for permissions again after a rebuild; if you update often, keep the same signing identity and install path.

For development on your own Mac, create a self-signed root certificate named `Caby Local Dev` in **Keychain Access → Certificate Assistant → Create a Certificate**, with the certificate type set to **Code Signing**. If it does not appear in `security find-identity -v -p codesigning`, set its **Code Signing** trust to **Always Trust**.

```bash
CABY_SIGN_IDENTITY='Caby Local Dev' ./Scripts/bundle.sh release --install
```

With only the Command Line Tools installed, the script uses the 26.5 SDK when it is present; set `CABY_SWIFT_SDK` to choose another.

</details>

**Windows** requires the .NET 10 SDK. Publishing with NativeAOT also needs the *Desktop development with C++* workload from the Visual Studio Build Tools.

```powershell
git clone -b windows https://github.com/4sa1ary9/Caby.git Caby-windows; cd Caby-windows
dotnet test
.\Scripts\publish-win.ps1 -Aot          # writes publish\win-x64-aot
```

## Documentation

The design documents are written in Chinese.

- [Master plan](Docs/PLAN.md)
- [Knowledge lists, inheritance and review](Docs/CURRICULUM_DESIGN.md)
- [Native UI and interaction](Docs/UI_UX_SPEC.md)
- [Providers, streaming protocol, cache and annotations](Docs/PROTOCOL_SPEC.md)
- [Open-source references and local verification](Docs/OPEN_SOURCE_REFERENCES.md)

## Acknowledgements

The interaction design takes cues from [Bob](https://bobtranslate.com) and [Easydict](https://github.com/tisfeng/Easydict). The macOS app uses [SelectedTextKit](https://github.com/tisfeng/SelectedTextKit), [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts), [AXSwift](https://github.com/tmandry/AXSwift) and [KeySender](https://github.com/jordanbaird/KeySender); the Windows app uses [Avalonia UI](https://github.com/AvaloniaUI/Avalonia) and [Microsoft.Data.Sqlite](https://github.com/dotnet/efcore). All of these are MIT-licensed; third-party licenses and copyright notices ship with the app.

## License

Caby is released under the [MIT License](LICENSE).
