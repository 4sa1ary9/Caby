<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/banner-dark.svg">
    <source media="(prefers-color-scheme: light)" srcset=".github/assets/banner-light.svg">
    <img alt="Caby：コードを選んで、文法を学ぶ。知っていることは飛ばす" src=".github/assets/banner-light.svg" width="100%">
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
  <a href="README.md">简体中文</a> &nbsp;·&nbsp; <a href="README.en.md">English</a> &nbsp;·&nbsp; <b>日本語</b>
</p>

<p align="center">
  <a href="#ダウンロードとインストール">ダウンロード</a> ·
  <a href="#機能">機能</a> ·
  <a href="#はじめかた">はじめかた</a> ·
  <a href="#ソースからビルド">ソースからビルド</a> ·
  <a href="#プライバシー">プライバシー</a>
</p>

---

Caby は、コードを読んでいるときに文法を解説してくれるネイティブのデスクトップアプリです。どのアプリでもコードやコマンドを選択してショートカットキーを押すと、そのコードが何をしているのか、どんな文法を使っているのかをフローティングパネルにストリーミング表示します。すでに身についている項目はスキップするか一言で済ませ、まだ知らない項目だけをしっかり解説します。

IDE プラグインでもチャットボットでもありません。Caby はメニューバー（Windows ではタスクトレイ）に常駐し、呼び出したときだけ現れます。学習状況はすべてローカルに保存され、使うモデルは自分で選べます。

> [!NOTE]
> アプリの画面表示は現在、簡体字中国語のみです。解説の言語は設定から英語などに切り替えられます。

## ダウンロードとインストール

| プラットフォーム | 動作環境 | ダウンロード | ステータス |
| :-- | :-- | :-- | :-- |
| **macOS** | macOS 14 Sonoma 以降、Apple シリコン | [`Caby-macOS-arm64.zip`](https://github.com/4sa1ary9/Caby/releases/latest/download/Caby-macOS-arm64.zip) | 安定版 |
| **Windows** | Windows 10 1903 以降 / Windows 11、x64 | [`Caby-Windows-x64.zip`](https://github.com/4sa1ary9/Caby/releases/latest/download/Caby-Windows-x64.zip) | プレビュー版 |

すべてのバージョンは [Releases](https://github.com/4sa1ary9/Caby/releases) にあります。

### macOS

**コマンドラインでインストール（推奨）**：ダウンロードして「アプリケーション」に展開し、起動します。アップデートするときは、メニューバーから Caby を終了してから同じコマンドを実行してください。

```bash
curl -fL -o /tmp/Caby.zip https://github.com/4sa1ary9/Caby/releases/latest/download/Caby-macOS-arm64.zip
rm -rf /Applications/Caby.app && ditto -x -k /tmp/Caby.zip /Applications
open /Applications/Caby.app
```

**手動でインストール**：

1. `Caby-macOS-arm64.zip` をダウンロードしてダブルクリックで展開し、`Caby.app` を「アプリケーション」フォルダにドラッグします。
2. Caby はまだ Apple の公証を受けていないため、初回起動時に「開発元を検証できません」と表示されます。「システム設定 → プライバシーとセキュリティ」を開き、画面下部の「このまま開く」をクリックしてください。ターミナルで次のコマンドを一度実行しても構いません。

   ```bash
   xattr -dr com.apple.quarantine /Applications/Caby.app
   ```

`curl` でダウンロードしたファイルには隔離属性が付かないため、コマンドラインでインストールした場合はこの警告は表示されません。

### Windows（プレビュー版）

> [!NOTE]
> Windows 版の機能は macOS 版と同等ですが、現在は実機での検証段階です。問題があれば [Issues](https://github.com/4sa1ary9/Caby/issues) でお知らせください。

**PowerShell でインストール（推奨）**：ダウンロードして `%LOCALAPPDATA%\Programs\Caby` に展開し、起動します。アップデートするときは、タスクトレイから Caby を終了してから同じコマンドを実行してください。

```powershell
$dir = "$env:LOCALAPPDATA\Programs\Caby"
Invoke-WebRequest https://github.com/4sa1ary9/Caby/releases/latest/download/Caby-Windows-x64.zip -OutFile "$env:TEMP\Caby.zip" -UseBasicParsing
Expand-Archive "$env:TEMP\Caby.zip" -DestinationPath $dir -Force
Start-Process "$dir\Caby.exe"
```

**手動でインストール**：

1. `Caby-Windows-x64.zip` をダウンロードして任意のフォルダに展開し、`Caby.exe` を実行します。アーカイブ内のほかのファイルは実行に必要なネイティブライブラリなので、同じフォルダに置いたままにしてください。
2. パッケージにはまだコード署名がありません。SmartScreen に「Windows によって PC が保護されました」と表示されたら、「詳細情報 → 実行」をクリックしてください。

## 機能

- **選択してすぐ解説**：コードを選択してショートカットキーを押すと、全体の解説と項目ごとの文法レッスンがストリーミングで表示されます。手入力のほか、スクリーンショットを撮ってシステムの OCR でコードを読み取ることもできます。「ロジック概要」「ロジック＋文法」「文法のみ」の 3 モードがあり、切り替えても生成済みの内容を再利用します。
- **あなたのレベルに合わせた解説**：各項目に「理解した」「慣れている」「習得済み」の印を付けられます。印によって次回の解説が変わります。詳しい解説、短いヒント、またはスキップです。
- **内蔵の知識ベース**：Python、C / C++、Java、Go、Rust、TypeScript、JavaScript、Shell / Linux、Git、汎用プログラミングのリストに加え、PyTorch、Transformers / PEFT、LangChain / LangGraph のフレームワークリストを収録し、合計 315 項目です。ほかの言語は汎用テンプレートから追加できます。
- **言語をまたいだ引き継ぎ**：「TypeScript → JavaScript」「C / C++ → Python」などの一方向の継承ルールを内蔵し、概念ごとに双方向の同期も有効にできます。ある言語で習得した書き方は、同じ書き方をする別の言語では繰り返し解説しません。
- **注釈付きコード表示**：上部のコード欄は、原文と行ごとの注釈付きコードを切り替えられます。コードと解説の双方向ジャンプ、折りたたみ、コピーに対応しています。Caby がエディタに書き戻すことはありません。
- **追加質問と復習**：選択したコードや特定の項目について追加で質問できます。知識ベースで習得済みの項目を見直し、いつでも未習得に戻せます。プロフィール、リスト、学習記録は JSON でエクスポート・インポートできます。
- **好きなモデルを使える**：OpenAI、Claude、DeepSeek、OpenRouter のプリセットに加え、Ollama や LM Studio などのローカルモデル、任意の OpenAI 互換サービスに対応しています。

### 印によって解説がどう変わるか

| 印 | 次にその項目が出てきたとき |
| :-- | :-- |
| 印なし | 詳しく解説。ほかの言語から習得済みとして継承・同期されている場合は、設定に応じてスキップまたは短縮 |
| 理解した | 詳しく解説 |
| 慣れている | 短いヒント |
| 習得済み | スキップ（必要に応じて展開可能） |

## はじめかた

1. 初回起動時に 3 ステップの初期設定を行います。役割、よく使う言語、すでに知っている項目を選びます。どのステップもスキップでき、あとから設定で変更できます。
2. 「設定 → サービス」を開き、プロバイダを選んで API キーを入力します。ローカルモデル（Ollama、LM Studio）にはキーは不要です。
3. macOS では、テキストの取得に「アクセシビリティ」、スクリーンショットに「画面収録」の権限が必要です。Caby の「設定 → 一般 → システム権限」から該当する設定画面を直接開けます。
4. 任意のアプリでコードを選択し、ショートカットキーを押します。

| 操作 | macOS | Windows |
| :-- | :-- | :-- |
| 選択範囲を解説 | <kbd>⌥</kbd> <kbd>C</kbd> | <kbd>Alt</kbd> + <kbd>C</kbd> |
| 手入力 | <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>C</kbd> | <kbd>Alt</kbd> + <kbd>Shift</kbd> + <kbd>C</kbd> |
| スクリーンショットから読み取り | <kbd>⌥</kbd> <kbd>⇧</kbd> <kbd>S</kbd> | <kbd>Alt</kbd> + <kbd>Shift</kbd> + <kbd>S</kbd> |

ショートカットはすべて設定で変更・解除できます。

<details>
<summary><b>macOS で権限を許可したのに動かない場合</b></summary>

1. メニューバーの Caby アイコンをクリックし、「設定… → 一般」を開いて、「システム権限」の該当項目にある「設定を開く」をクリックします。
2. 「システム設定 → プライバシーとセキュリティ」で、「アクセシビリティ」と「画面とシステムオーディオの録音」（macOS のバージョンによっては「画面収録」）の Caby をオンにします。
3. アップデート後も未許可と表示される場合は、古い項目を選択して「−」で削除します。一覧に Caby がない場合は「＋」をクリックし、`/Applications/Caby.app` を選んでオンにします。
4. 画面収録を許可したあと「終了して再度開く」と表示されたら、その指示に従うか、Caby の「システム権限」で「Caby を再起動」をクリックします。

Caby は常に `/Applications/Caby.app` から起動してください。ほかの場所にある古いコピーがシステム設定で選ばれるのを防げます。

</details>

## プライバシー

- アカウントもクラウドサービスもありません。学習状況、解説の履歴、キャッシュはローカルの SQLite データベースにのみ保存されます。
- リクエストは選択中のサービスにのみ送信されます。「完全なコンテキストを読み取る」は初期状態でオフで、オフのあいだは選択範囲外のソースコード、ファイルパス、ウィンドウタイトルを送信しません。
- API キーは macOS のキーチェーンまたは Windows の DPAPI に保存され、ログ、バックアップ、エクスポートには書き込まれません。

## ソースからビルド

プラットフォームごとにブランチが分かれています。

| ブランチ | 内容 |
| :-- | :-- |
| [`main`](https://github.com/4sa1ary9/Caby/tree/main) | macOS 版：Swift 6、AppKit + SwiftUI、製品・設計ドキュメント |
| [`windows`](https://github.com/4sa1ary9/Caby/tree/windows) | Windows 版：C#、.NET 10、Avalonia UI、リリースは NativeAOT |

**macOS**：Swift 6.3 以降が必要で、デプロイメントターゲットは macOS 14 です。

```bash
git clone https://github.com/4sa1ary9/Caby.git && cd Caby
./Scripts/bundle.sh release             # build/Caby.app を出力
./Scripts/bundle.sh release --install   # ビルドして /Applications/Caby.app を置き換え
```

<details>
<summary><b>ローカルでのコード署名</b></summary>

スクリプトは、`CABY_SIGN_IDENTITY` が指定されていればその署名 ID を使い、なければローカルの `Caby Local Dev` 証明書、それもなければアドホック署名を使います。アドホック署名はビルドごとに変わるため、再ビルド後に macOS が権限を再度求めることがあります。頻繁に更新する場合は、同じ署名 ID とインストール先を使い続けてください。

自分の Mac だけで開発する場合は、「キーチェーンアクセス → 証明書アシスタント → 証明書を作成」で `Caby Local Dev` という名前の自己署名ルート証明書を作成し、証明書のタイプを「コード署名」にします。`security find-identity -v -p codesigning` の結果に表示されない場合は、証明書の詳細で「コード署名」の信頼設定を「常に信頼」にしてください。

```bash
CABY_SIGN_IDENTITY='Caby Local Dev' ./Scripts/bundle.sh release --install
```

Command Line Tools のみがインストールされている環境では、26.5 SDK があれば自動的にそれを使います。別の SDK を使う場合は `CABY_SWIFT_SDK` で指定してください。

</details>

**Windows**：.NET 10 SDK が必要です。NativeAOT で発行するには、Visual Studio Build Tools の「C++ によるデスクトップ開発」ワークロードも必要です。

```powershell
git clone -b windows https://github.com/4sa1ary9/Caby.git Caby-windows; cd Caby-windows
dotnet test
.\Scripts\publish-win.ps1 -Aot          # publish\win-x64-aot を出力
```

## ドキュメント

設計ドキュメントは中国語で書かれています。

- [マスタープラン](Docs/PLAN.md)
- [知識リスト、継承、復習](Docs/CURRICULUM_DESIGN.md)
- [ネイティブ UI と操作](Docs/UI_UX_SPEC.md)
- [プロバイダ、ストリーミングプロトコル、キャッシュ、注釈](Docs/PROTOCOL_SPEC.md)
- [オープンソースの参考資料とローカル検証](Docs/OPEN_SOURCE_REFERENCES.md)

## 謝辞

操作体験は [Bob](https://bobtranslate.com) と [Easydict](https://github.com/tisfeng/Easydict) を参考にしています。macOS 版は [SelectedTextKit](https://github.com/tisfeng/SelectedTextKit)、[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts)、[AXSwift](https://github.com/tmandry/AXSwift)、[KeySender](https://github.com/jordanbaird/KeySender) を、Windows 版は [Avalonia UI](https://github.com/AvaloniaUI/Avalonia) と [Microsoft.Data.Sqlite](https://github.com/dotnet/efcore) を使用しています。いずれも MIT ライセンスです。サードパーティのライセンスと著作権表示はアプリに同梱されています。

## ライセンス

Caby は [MIT ライセンス](LICENSE) で公開されています。
