[![ライセンス: MIT](https://img.shields.io/badge/%E3%83%A9%E3%82%A4%E3%82%BB%E3%83%B3%E3%82%B9-MIT-2e7d32)](LICENSE)
[![外部ライブラリ: なし](https://img.shields.io/badge/%E5%A4%96%E9%83%A8%E3%83%A9%E3%82%A4%E3%83%96%E3%83%A9%E3%83%AA-%E3%81%AA%E3%81%97-1565c0)](Package.swift)

# MacExplorer

日本語 | [English](#english)

Windows のエクスプローラーに近い操作で使える、Mac 用のファイラー(ファイル管理アプリ)です。
Enter で開く、F2 で名前を変える、Ctrl+X / Ctrl+V で移動する、といった操作がそのまま使えます。

- **対応環境:** Apple Silicon の Mac、macOS 13 以降
- **表示言語:** 日本語

![詳細表示の画面。左にクイック アクセスとクラウド ドライブのツリー、右にファイルの一覧](docs/screenshot-details.png)

| 「PC」画面 | 大アイコン | ダークモード |
|---|---|---|
| [![「PC」画面。フォルダー、クラウド ドライブ、ドライブの空き容量が並ぶ](docs/screenshot-pc.png)](docs/screenshot-pc.png) | [![大アイコン表示の画面。画像の縮小表示が並ぶ](docs/screenshot-icons.png)](docs/screenshot-icons.png) | [![ダークモードの詳細表示](docs/screenshot-dark.png)](docs/screenshot-dark.png) |

画像をクリックすると拡大できます。

## 主な機能

- **左のツリー:** クイック アクセス、クラウド ドライブ、ドライブを一覧できます
- **クラウド ドライブ:** iCloud Drive、OneDrive、Google Drive、Dropbox などを自動で表示します
- **表示方法:** 特大・大・中・小アイコン、一覧、詳細の 6 種類
- **アドレス バー:** 階層のクリックでも、パスの直接入力でも移動できます
- **コピーと移動:** 進行状況を表示し、同じ名前があるときは置き換え・スキップ・両方保持を選べます
- **元に戻す:** コピー、移動、名前の変更、ごみ箱への移動などを取り消せます
- **ZIP:** 圧縮と展開ができ、日本語のファイル名にも対応しています
- **ダークモード:** macOS の外観設定に合わせて切り替わります
- **そのほか:** タブ、検索、プレビュー、クイックルック、プロパティ、ネットワーク ドライブへの接続

## インストール

1. このリポジトリーの Releases から DMG をダウンロードして開きます。
2. `MacExplorer.app` を「アプリケーション」フォルダーへドラッグします。
3. アプリを開きます。

Apple の公証を受けていないため、初回は macOS に止められることがあります。そのときは次の手順で開いてください。

### 初回に「開けません」と出たとき

画像は macOS 27.3 のものです。

**①** 警告の「完了」を押して閉じます。「ゴミ箱に入れる」は押さないでください。

**②**「システム設定 > プライバシーとセキュリティ」を開き、下のほうにある「セキュリティ」で「このまま開く」を押します。

<img src="docs/permission-first-launch.png" width="508" alt="「セキュリティ」の欄。MacExplorer.app がブロックされたという表示の横の「このまま開く」に 2 の印">

**③** 確認の画面が出たら、案内に従って開きます。パスワードや Touch ID を求められることがあります。

「このまま開く」が見当たらないときは、もう一度アプリを開いて警告を出してから、設定画面を確認してください。

### フォルダーへのアクセスを確認されたとき

デスクトップ、書類、ダウンロード、OneDrive、外付けドライブなどを初めて開くと、macOS がアクセスしてよいかを確認することがあります。
中身を表示するには許可してください。

### ごみ箱や保護されたフォルダーを表示する(必要な場合だけ)

ふだんのフォルダーを使うだけなら、この設定は不要です。

**①** メニューの「MacExplorer > フルディスクアクセスの設定…」を選びます。

**②**「プライバシーとセキュリティ」の一覧が開いたら、「フルディスクアクセス」を選びます。

<img src="docs/permission-full-disk-1.png" width="320" alt="「プライバシーとセキュリティ」の一覧。「フルディスクアクセス」に 2 の印">

**③** MacExplorer.app のスイッチをオンにします。

<img src="docs/permission-full-disk-2.png" width="508" alt="「フルディスクアクセス」の画面。MacExplorer.app のオンになったスイッチに 3 の印">

パスワードやアプリの再起動を求められたら、画面の案内に従ってください。
一覧に MacExplorer がないときは、「+」を押して「アプリケーション」フォルダーの MacExplorer を選びます。

この許可は、保護されたフォルダーを含むすべてのファイルを扱えるようにするものです。不要になったら、同じ画面でオフにできます。
アプリを更新したあとにごみ箱が表示されなくなったら、スイッチを一度オフにしてからオンに戻してください。

### フォルダーを Finder の代わりに MacExplorer で開く(必要な場合だけ)

メニューの「MacExplorer > 既定のファイラーにする…」を選びます。同じメニューで Finder に戻せます。
既定のファイラーにしても、デスクトップの表示は引き続き Finder が受け持ちます。

## ショートカット キー

Alt は Mac の option キーです。Ctrl+C / X / V / Z / A は、⌘ でも同じように使えます。

| キー | 動作 |
|---|---|
| Enter / Space | 開く / クイックルック |
| F2 / F5 | 名前の変更 / 更新 |
| Ctrl+C / Ctrl+X / Ctrl+V | コピー / 切り取り / 貼り付け |
| Ctrl+Z / Ctrl+Y | 元に戻す / やり直し |
| Del(fn+delete)/ Shift+Del | ごみ箱へ移動 / 完全に削除 |
| Alt+← / Alt+→ / Alt+↑ | 戻る / 進む / 上のフォルダーへ |
| Ctrl+N / Ctrl+T / Ctrl+W | 新しいウィンドウ / 新しいタブ / 閉じる |
| Ctrl+Shift+N | 新しいフォルダー |
| Ctrl+F / Ctrl+L | 検索 / アドレス バーに入力 |
| Alt+Enter / Alt+P | プロパティ / プレビュー |
| Ctrl+Shift+1〜6 | 表示方法の切り替え |
| Ctrl+H | 隠しファイルの表示 |

ドラッグは、同じドライブ内なら移動、別のドライブへはコピーになります。
option を押しながらでコピー、shift または ⌘ で移動、control でショートカットの作成です。

## 開発者向け

### ビルド

Swift 5.9 以降(Xcode 15 以降)が必要です。

```bash
scripts/build.sh             # dist/ にアプリと DMG を作成
scripts/build.sh --app-only  # アプリだけを作成
```

署名は既定でアドホック署名です。証明書を使う場合は `SIGN_ID="Developer ID Application: …"` を指定します。

### テスト

```bash
swift test                                                # ファイル操作
MX_SELFTEST=1 MX_PASTEBOARD=mxtest swift run MacExplorer  # 実際のウィンドウでのキー・マウス操作
```

クラウド ドライブの表示も試す場合は、`OneDrive-Personal` と `GoogleDrive-test@example.com/マイドライブ` を置いたフォルダーを `MX_CLOUDROOT` に指定します。

### 構成

| 場所 | 内容 |
|---|---|
| `Sources/ExplorerCore` | コピー、移動、取り消し、圧縮、クラウド ドライブの検出 |
| `Sources/MacExplorer` | 画面と操作(AppKit) |
| `Tests` | ファイル操作のテスト |
| `scripts` | ビルドとアイコンの作成 |

## 変更履歴

[CHANGELOG.md](CHANGELOG.md) を参照してください。

## ライセンス

[MIT License](LICENSE) です。著作権表示とライセンス文を残せば、商用も含めて自由に使用・改変・再配布できます。

外部のライブラリや素材は同梱していません。macOS 標準の機能だけで動き、アプリのアイコンは `scripts/icon.swift` で描いた自作のものです。

Windows は Microsoft の商標、Mac、macOS、Finder は Apple の商標です。本アプリは両社と関係のない非公式のものです。

---

## English

MacExplorer is a file manager for Mac that works much like Windows File Explorer.
Press Enter to open, F2 to rename, and Ctrl+X / Ctrl+V to move files.

- **Requirements:** Apple Silicon Mac, macOS 13 or later
- **App language:** Japanese only

![Details view with Quick Access and cloud drives on the left and files on the right](docs/screenshot-details.png)

| "PC" view | Large icons | Dark mode |
|---|---|---|
| [!["PC" view with folders, cloud drives and disk space](docs/screenshot-pc.png)](docs/screenshot-pc.png) | [![Large icons view with image thumbnails](docs/screenshot-icons.png)](docs/screenshot-icons.png) | [![Details view in dark mode](docs/screenshot-dark.png)](docs/screenshot-dark.png) |

### Features

- Folder tree with Quick Access, cloud drives and disks
- Automatic listing of iCloud Drive, OneDrive, Google Drive, Dropbox and others
- Six view modes: extra large, large, medium and small icons, list, and details
- Address bar with clickable folders and direct path entry
- Copy and move with progress, and a choice to replace, skip or keep both when names clash
- Undo for copying, moving, renaming and moving to the Trash
- ZIP compression and extraction, including Japanese file names
- Dark mode that follows the macOS appearance setting
- Tabs, search, preview pane, Quick Look, properties and network drives

### Installation

1. Download the DMG from this repository's Releases and open it.
2. Drag `MacExplorer.app` to the Applications folder.
3. Open the app.

The app is not notarized by Apple, so macOS may block it the first time.

#### If macOS blocks the app

The images show macOS 27.3 in Japanese.

1. Close the warning with "Done". Do not choose "Move to Trash".
2. Go to System Settings > Privacy & Security, scroll down to Security, and click "Open Anyway" (「このまま開く」).
3. Follow the confirmation on screen. macOS may ask for your password or Touch ID.

<img src="docs/permission-first-launch.png" width="508" alt="Step 2: the Open Anyway button in the Security section">

macOS may also ask for access when you first open the Desktop, Documents, Downloads, a cloud drive or an external drive. Allow it to see the contents.

#### Showing the Trash and protected folders (optional)

1. Choose 「フルディスクアクセスの設定…」 (Full Disk Access settings) from the MacExplorer menu.
2. Select Full Disk Access in the list.
3. Turn on MacExplorer.app. If it is not listed, click "+" and choose it from the Applications folder.

<img src="docs/permission-full-disk-1.png" width="320" alt="Step 2: Full Disk Access in the Privacy & Security list">

<img src="docs/permission-full-disk-2.png" width="508" alt="Step 3: the switch for MacExplorer.app">

This lets the app work with all files, including protected ones. You can turn it off on the same page.

#### Opening folders in MacExplorer instead of Finder (optional)

Choose 「既定のファイラーにする…」 (Make default file manager) from the MacExplorer menu. The same item switches back to Finder.

### Keyboard shortcuts

Alt is the option key. Ctrl+C / X / V / Z / A also work with ⌘.

| Keys | Action |
|---|---|
| Enter / Space | Open / Quick Look |
| F2 / F5 | Rename / Refresh |
| Ctrl+C / Ctrl+X / Ctrl+V | Copy / Cut / Paste |
| Ctrl+Z / Ctrl+Y | Undo / Redo |
| Del (fn+delete) / Shift+Del | Move to Trash / Delete permanently |
| Alt+← / Alt+→ / Alt+↑ | Back / Forward / Parent folder |
| Ctrl+N / Ctrl+T / Ctrl+W | New window / New tab / Close |
| Ctrl+Shift+N | New folder |
| Ctrl+F / Ctrl+L | Search / Address bar |
| Alt+Enter / Alt+P | Properties / Preview pane |
| Ctrl+Shift+1–6 | Change view mode |
| Ctrl+H | Show hidden files |

### Building

Swift 5.9 or later (Xcode 15 or later) is required.

```bash
scripts/build.sh   # creates the app and DMG in dist/
swift test         # runs the file operation tests
```

### License

Released under the [MIT License](LICENSE). No third-party libraries or assets are included.

Windows is a trademark of Microsoft. Mac, macOS and Finder are trademarks of Apple. This is an unofficial app, not affiliated with either company.
