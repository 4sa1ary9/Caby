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

> [!IMPORTANT]
> Caby is not part of the Apple Developer Program yet, so the download is not notarized by Apple. This only means macOS cannot confirm who the developer is; it does not mean anything is wrong with the app. The source is fully open, and you can [build it yourself](#build-from-source). When you download Caby in a browser, macOS blocks the first launch. Allow it once with the steps below and later launches and upgrades open normally.

#### Option 1: Command line (recommended)

This avoids the block entirely. Press <kbd>⌘</kbd> <kbd>Space</kbd>, type **Terminal** and press Return, then paste these three lines and press Return:

```bash
curl -fL -o /tmp/Caby.zip https://github.com/4sa1ary9/Caby/releases/latest/download/Caby-macOS-arm64.zip
rm -rf /Applications/Caby.app && ditto -x -k /tmp/Caby.zip /Applications
open /Applications/Caby.app
```

Files downloaded with `curl` carry no quarantine flag, so macOS skips the first-launch check. To upgrade, quit Caby from the menu bar and run the same commands again.

#### Option 2: Manual download

1. Download [`Caby-macOS-arm64.zip`](https://github.com/4sa1ary9/Caby/releases/latest/download/Caby-macOS-arm64.zip) and double-click it to unzip.
2. Drag `Caby.app` into the Applications folder. Move it there before opening it: if you open it straight from Downloads, macOS runs it from a temporary location and permissions you grant later may not stick.
3. Double-click Caby in Applications. macOS shows a warning. Allow it for your macOS version:

   **macOS 15 Sequoia or later**

   1. When you see **“Caby” Not Opened**, click **Done**. Do not click **Move to Trash**.
   2. Open **System Settings → Privacy & Security**, scroll down to **Security**, find **“Caby” was blocked to protect your Mac**, and click **Open Anyway**.
   3. Confirm with your login password or Touch ID. If another prompt appears, click **Open Anyway**.

   **macOS 14 Sonoma**

   In Applications, Control-click (or right-click) Caby, choose **Open**, then click **Open** in the prompt.

   **Open Anyway** is only shown for about an hour after the block. If you cannot find it, double-click Caby once more and go back to **Privacy & Security**.

You can also skip the clicks: run this command in Terminal to remove the quarantine flag, then double-click Caby. If macOS says **“Caby” is damaged and can’t be opened**, run the same command.

```bash
xattr -dr com.apple.quarantine /Applications/Caby.app
```

#### Grant permissions

Caby has no Dock icon. Once it is running, look for its icon in the menu bar at the top right of the screen. It needs two system permissions:

| Permission | Used for | Without it |
| :-- | :-- | :-- |
| Accessibility | Reading the code you select in other apps | No selection capture; typing code in still works |
| Screen Recording | Capturing a screen region and recognizing code with on-device OCR | No screenshot capture; everything else works |

1. On first launch, the first setup step asks for these permissions. You can come back later: click the Caby icon in the menu bar and open **Settings… → General → System permissions**.
2. Click **Open Settings** next to **Accessibility**. macOS adds Caby to the list and opens System Settings; if a system prompt appears first, click **Open System Settings**. Turn Caby on and enter your password if asked.
3. If you want screenshot capture, turn on **Screen Recording** the same way. When macOS asks, choose **Quit & Reopen**, or go back to Caby and click **Restart Caby**.
4. Back in Caby, both items should read as granted.

Every release is signed with the same identity, so permissions usually carry over when you upgrade.

<details>
<summary><b>Permissions granted but nothing happens?</b></summary>

1. In **System Settings → Privacy & Security**, check that Caby is turned on under **Accessibility** and under **Screen & System Audio Recording** (called **Screen Recording** on some macOS versions).
2. If Caby still shows as not granted after an upgrade, select the old Caby entry and click **−**. If Caby is missing from the list, click **+**, choose `/Applications/Caby.app` and turn it on.
3. Screen Recording takes effect only after Caby restarts.

Always launch Caby from `/Applications/Caby.app`, so System Settings does not pick up an old copy elsewhere.

</details>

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
- **Quick translation (macOS).** Translate a selection, a screenshot, text you type, or the source from a lesson. Caby tries to rejoin wrapped lines and split words in selected or captured prose. Single English words and identifiers get short definitions. Click the model name to switch services or compare translations. Click the panel title or press ⌘I to show or hide the source. Caby remembers this choice separately for selections and screenshots. You can also edit the source, change the target language, and copy the translation.
- **Copy text from a screenshot (macOS).** OCR runs locally and copies the text to your clipboard. Press ↩ to translate it. The separate Translate Screenshot action sends the recognized text to the active service immediately. The image stays on your Mac.
- **Custom frameworks (macOS).** Caby matches the names and aliases of frameworks you add to the knowledge library in imports and calls, and includes their topics in lessons.
- **Lessons at your level.** Mark any topic as *understood*, *familiar* or *mastered*. The mark decides the next lesson: a full explanation, a brief note, or nothing at all.
- **Built-in knowledge base.** 315 topics across Python, C / C++, Java, Go, Rust, TypeScript, JavaScript, Shell / Linux, Git and general programming, plus framework lists for PyTorch, Transformers / PEFT and LangChain / LangGraph. Any other language can be added from the general template.
- **Knowledge that carries over.** Built-in one-way rules such as TypeScript → JavaScript and C / C++ → Python, plus optional per-concept sync. Syntax you have mastered in one language is not taught again where another language writes it the same way.
- **Annotated code view.** The code box at the top switches between the original and a line-by-line annotated copy, links code and lesson both ways, folds and copies. Caby never writes back to your editor.
- **Follow-ups and review.** Ask a follow-up about the snippet or a single topic. Manage lists and topics, adjust familiarity per topic, and review mastered topics under Settings → Knowledge. Your profile, lists and progress export to and import from JSON.
- **Bring your own model.** Presets for OpenAI, Claude, DeepSeek and OpenRouter, local models through Ollama and LM Studio, and any OpenAI-compatible endpoint.

### How marks change the lesson

| Mark | Next time the topic appears |
| :-- | :-- |
| Unmarked | Full lesson, unless the topic is inherited or synced as mastered from another language; then it is skipped or shortened according to your settings |
| Understood | Full lesson |
| Familiar | Brief note |
| Mastered | Skipped, expandable on demand |

## Getting started

1. On first launch, walk through the setup: your role, the languages you use, and the topics you already know. On macOS it starts by asking for system permissions; see [Grant permissions](#grant-permissions). Every step can be skipped and changed later in Settings.
2. Open **Settings → Services**, pick a provider and paste your API key. Local models (Ollama, LM Studio) need no key.
3. Select code in any app and press the shortcut.

| Action | macOS | Windows |
| :-- | :-- | :-- |
| Explain selection | <kbd>⌥</kbd> <kbd>C</kbd> | <kbd>Alt</kbd> + <kbd>C</kbd> |
| Type code in | <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>C</kbd> | <kbd>Alt</kbd> + <kbd>Shift</kbd> + <kbd>C</kbd> |
| Explain code in a screenshot | <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>S</kbd> | <kbd>Alt</kbd> + <kbd>Shift</kbd> + <kbd>S</kbd> |
| Translate selection | <kbd>⌥</kbd> <kbd>D</kbd> | — |
| Translate screenshot | <kbd>⌥</kbd> <kbd>S</kbd> | — |
| Type text to translate | <kbd>⌥</kbd> <kbd>A</kbd> | — |
| Copy text from screenshot | — | — |

All shortcuts can be changed or cleared in Settings.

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
