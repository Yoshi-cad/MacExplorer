[![ライセンス: MIT](https://img.shields.io/badge/%E3%83%A9%E3%82%A4%E3%82%BB%E3%83%B3%E3%82%B9-MIT-2e7d32)](LICENSE)
[![外部ライブラリ: なし](https://img.shields.io/badge/%E5%A4%96%E9%83%A8%E3%83%A9%E3%82%A4%E3%83%96%E3%83%A9%E3%83%AA-%E3%81%AA%E3%81%97-1565c0)](Package.swift)

<img src="docs/icon.png" width="128" alt="MacExplorer のアイコン">

# MacExplorer

日本語 | [English](#english)

Windows のエクスプローラーに近い操作で使える、Mac 用のファイラー(ファイル管理アプリ)です。
Enter で開く、F2 で名前を変える、Ctrl+X / Ctrl+V で移動する、といった操作がそのまま使えます。

- **対応環境:** Apple Silicon の Mac、macOS 13 以降
- **表示言語:** 日本語、英語(macOS の言語に合わせて切り替わります)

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
- **名前の一括変更:** 連番、文字の追加・置換を、結果を確かめながらまとめて実行できます。写真の撮影日時順にも対応しています
- **元に戻す:** コピー、移動、名前の変更、ごみ箱への移動などを取り消せます
- **ZIP:** 圧縮と展開ができ、日本語のファイル名にも対応しています
- **ダークモード:** macOS の外観設定に合わせて切り替わります
- **そのほか:** タブ、検索、プレビュー、クイックルック、プロパティ、ネットワーク ドライブへの接続

## インストール

1. このリポジトリーの [Releases](https://github.com/Yoshi-cad/MacExplorer/releases/latest) を開き、「Assets」にある `MacExplorer-○.○.○-arm64.dmg` をダウンロードして開きます(○ はバージョンの番号です)。
2. `MacExplorer.app` を `Applications`(アプリケーション)フォルダーへドラッグします。

   <img src="docs/install-1-dmg.png" width="380" alt="DMG を開いた画面。MacExplorer.app から Applications フォルダーへの矢印">

3. 「アプリケーション」フォルダーの MacExplorer を開きます。初回は警告が出るので、次の手順で許可します。

### 初回に「開いていません」と出たら

MacExplorer は Apple の公証(Apple による事前の確認)を受けていないため、初回は macOS に止められます。
ダウンロード元がこのリポジトリーの Releases であることを確かめてから進めてください。画像は macOS 27.3 のものです。

**①** 警告が出たら「**完了**」を押します。青い「ゴミ箱に入れる」を押すと、アプリが削除されるので注意してください。

<img src="docs/install-2-warning.png" width="296" alt="「MacExplorer.app は開いていません」という警告。「完了」に 1 の印">

**②** 画面左上のアップルメニューから「システム設定」を開き、「プライバシーとセキュリティ」を選びます。一番下までスクロールし、「"MacExplorer.app" がブロックされました」の横にある「**このまま開く**」を押します。

<img src="docs/install-3-open-anyway.png" width="508" alt="「プライバシーとセキュリティ」のセキュリティ欄。「このまま開く」に 2 の印">

この表示は、①で「完了」を押したあとに出ます。見当たらないときは、もう一度 MacExplorer を開いて①からやり直してください。

**③** もう一度確認画面が出たら、開くほうを選びます。パスワードや Touch ID を求められたら、画面の案内に従ってください。

MacExplorer のウィンドウが開けば起動は完了です。この操作は初回だけですが、更新版を入れたときは再び必要になることがあります。

### フォルダーへのアクセスを確認されたら

デスクトップ、書類、ダウンロード、OneDrive、外付けドライブなどを初めて開くと、macOS がアクセスしてよいかを確認することがあります。
中身を表示するには「許可」を選んでください。

**ふだんのフォルダーを使うだけなら、準備はここまでです。** 次の 2 つは、必要な場合だけ設定してください。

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

## 名前の一括変更

1. ファイルを選んで Shift+F2 を押すか、ツールバーの「一括変更」を押します。何も選んでいないときは、表示中のファイルすべてが対象です。
2. 左側で変更内容を決めます。変更後の名前は右の一覧にすぐ表示されます。
3. 列見出しのクリックか行のドラッグで、連番を付ける順番を決めます。最初はエクスプローラーの表示順です。
4. 「○ 個の名前を変更」を押します。Ctrl+Z でまとめて元に戻せます。

フォルダーを選んだときは「対象」で、フォルダー自体の名前か、中のファイルかを選べます。
拡張子は変わりません。名前が重複するときは実行できず、既存のファイルを上書きすることもありません。
撮影日時の記録がないファイルや動画、クラウドから未ダウンロードの写真は、撮影日時順では最後に並びます。

この機能だけを Mac 風の画面で使いたい場合は、[MacRenamer](https://github.com/Yoshi-cad/MacRenamer) があります。

## ショートカット キー

Alt は Mac の option キーです。Ctrl+C / X / V / Z / A は、⌘ でも同じように使えます。

| キー | 動作 |
|---|---|
| Enter / Space | 開く / クイックルック |
| F2 / F5 | 名前の変更 / 更新 |
| Shift+F2 | 名前の一括変更 |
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
| `Sources/RenameCore` | 名前の一括変更(MacRenamer と共通) |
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
- **App language:** English and Japanese (follows the macOS language)

![Details view with Quick Access and cloud drives on the left and files on the right](docs/en-screenshot-details.png)

| "PC" view | Large icons | Dark mode |
|---|---|---|
| [!["PC" view with folders, cloud drives and disk space](docs/en-screenshot-pc.png)](docs/en-screenshot-pc.png) | [![Large icons view with image thumbnails](docs/en-screenshot-icons.png)](docs/en-screenshot-icons.png) | [![Details view in dark mode](docs/en-screenshot-dark.png)](docs/en-screenshot-dark.png) |

Click an image to enlarge it.

### Features

- **Folder tree:** shows Quick Access, cloud drives and disks on the left
- **Cloud drives:** iCloud Drive, OneDrive, Google Drive, Dropbox and others appear automatically
- **View modes:** six in total: extra large, large, medium and small icons, list, and details
- **Address bar:** click a folder in the path or type a path directly
- **Copy and move:** shows progress, and lets you replace, skip or keep both when names clash
- **Batch rename:** numbers items and adds or replaces text, with a live preview of the results. Sorting by photo capture date is supported
- **Undo:** reverses copying, moving, renaming, moving to the Trash and more
- **ZIP:** compresses and extracts, including Japanese file names
- **Dark mode:** follows the macOS appearance setting
- **Also included:** tabs, search, preview pane, Quick Look, properties and network drives

### Installation

1. Open this repository's [Releases](https://github.com/Yoshi-cad/MacExplorer/releases/latest), then download and open the DMG listed under Assets.
2. Drag `MacExplorer.app` to the Applications folder.

   <img src="docs/install-1-dmg.png" width="380" alt="Drag MacExplorer.app to the Applications folder">

3. Open MacExplorer from the Applications folder. A warning appears the first time; follow the steps below.

#### If macOS says the app was not opened

The app is not notarized by Apple, so macOS blocks it the first time. Make sure you downloaded it from this repository's Releases, then follow these steps. The images show macOS 27.3.

1. In the warning, click "Done" (「完了」 in the image, which shows the warning in Japanese). Do not click the blue button, which moves the app to the Trash.

   <img src="docs/install-2-warning.png" width="296" alt="Step 1: click Done in the warning">

2. Go to System Settings > Privacy & Security, scroll to the bottom and click "Open Anyway" next to the message about MacExplorer.app. If it is not there, open MacExplorer again and repeat step 1.

   <img src="docs/en-install-3-open-anyway.png" width="504" alt="Step 2: click Open Anyway in Privacy & Security">

3. If macOS asks again, choose to open the app and follow the instructions for your password or Touch ID.

Setup is complete when the MacExplorer window opens. You may need to repeat this after installing an update.

#### If macOS asks for access to a folder

macOS may ask for access when you first open the Desktop, Documents, Downloads, a cloud drive or an external drive. Allow it to see the contents.

**If you only use everyday folders, you are ready to go.** Set up the next two only if you need them.

#### Showing the Trash and protected folders (optional)

1. Choose "Full Disk Access Settings…" from the MacExplorer menu.
2. Select Full Disk Access in the list.
3. Turn on MacExplorer.app. If it is not listed, click "+" and choose it from the Applications folder.

<img src="docs/en-permission-full-disk-1.png" width="320" alt="Step 2: Full Disk Access in the Privacy & Security list">

<img src="docs/en-permission-full-disk-2.png" width="508" alt="Step 3: the switch for MacExplorer.app">

If macOS asks for your password or to reopen the app, follow the instructions on screen.

This lets the app work with all files, including protected ones. You can turn it off on the same page.
If the Trash stops appearing after an update, turn the switch off and on again.

#### Opening folders in MacExplorer instead of Finder (optional)

Choose "Make Default File Manager…" from the MacExplorer menu. The same item switches back to Finder.
Finder continues to manage the desktop itself.

### Batch rename

1. Select files and press Shift+F2, or click "Batch Rename" in the toolbar. If nothing is selected, all files shown are included.
2. Choose the changes on the left. The new names appear immediately in the list on the right.
3. Click a column header or drag rows to set the numbering order. The list starts in the order shown in MacExplorer.
4. Click "Rename ○ Items". Press Ctrl+Z to undo them all at once.

If you selected folders, use the "Rename" menu to choose between the folder names and the files inside.
File extensions are not changed. You cannot run a rename that would create duplicate names, and existing files are never overwritten.
When sorting by capture date, files without one, videos, and photos not yet downloaded from the cloud are listed last.

If you want only this feature in a Mac-style window, try [MacRenamer](https://github.com/Yoshi-cad/MacRenamer#english).

### Keyboard shortcuts

Alt is the option key. Ctrl+C / X / V / Z / A also work with ⌘.

| Keys | Action |
|---|---|
| Enter / Space | Open / Quick Look |
| F2 / F5 | Rename / Refresh |
| Shift+F2 | Batch rename |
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

Dragging moves items within the same drive and copies them to a different drive.
Hold option to copy, shift or ⌘ to move, or control to create a shortcut.

### For developers

#### Building

Swift 5.9 or later (Xcode 15 or later) is required.

```bash
scripts/build.sh             # creates the app and DMG in dist/
scripts/build.sh --app-only  # creates the app only
```

The app is ad-hoc signed by default. To use a certificate, set `SIGN_ID="Developer ID Application: …"`.

#### Testing

```bash
swift test                                                # file operations
MX_SELFTEST=1 MX_PASTEBOARD=mxtest swift run MacExplorer  # keyboard and mouse actions in a real window
```

To test cloud drives as well, set `MX_CLOUDROOT` to a folder that contains `OneDrive-Personal` and `GoogleDrive-test@example.com/マイドライブ`.

#### Structure

| Location | Contents |
|---|---|
| `Sources/ExplorerCore` | Copy, move, undo, compression and cloud drive detection |
| `Sources/RenameCore` | Batch rename (shared with MacRenamer) |
| `Sources/MacExplorer` | Windows and controls (AppKit) |
| `Tests` | File operation tests |
| `scripts` | Build and icon creation |

### Changelog

See [CHANGELOG.md](CHANGELOG.md) (in Japanese).

### License

Released under the [MIT License](LICENSE). You are free to use, modify and redistribute it, including commercially, as long as you keep the copyright and license notices.

No third-party libraries or assets are included. The app uses only what comes with macOS, and its icon is original, drawn by `scripts/icon.swift`.

Windows is a trademark of Microsoft. Mac, macOS and Finder are trademarks of Apple. This is an unofficial app, not affiliated with either company.
