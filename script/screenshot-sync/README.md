# Screenshot Sync

Windows の通知領域でスクリーンショットを監視し、コピー完了後に Linux 用のパスをクリップボードへ送る。元画像は残す。Windows の対話セッションで実行する。

## 起動

Windows PowerShell または pwsh で実行する。ビルドには .NET 10 SDK が必要。初回は NuGet から Tomlyn を復元する。

```powershell
Set-Location "$HOME\.dotfiles\script\screenshot-sync"
.\Build.ps1 -Test
.\bin\ScreenshotSync.exe
```

ログオン時の起動は `.\Startup.ps1` で登録、`.\Startup.ps1 -Remove` で解除する。ビルドし直す前にトレイの Exit で終了する。多重起動はできない。

## 保存先

初期設定では WSL 用のローカルフォルダだけが有効。個人設定を作るには初回だけ以下を実行する。sync.local.toml は Git の管理対象外。

```powershell
Copy-Item .\sync.toml .\sync.local.toml -Confirm
notepad .\sync.local.toml
```

たとえば、WSL と Linux サーバーの両方から同じ画像を ~/screenshots/ で参照する場合、[[sources]] より前を次のようにする。

```toml
[clipboard]
enabled = true
format = '~/screenshots/{filename}'

[[destinations]]
name = 'wsl'
type = 'local'
windows = '%USERPROFILE%\Pictures\CLI-Shots'
enabled = true

[[destinations]]
name = 'linux2'
type = 'scp'
host = 'linux2'
path = '/home/kshu/screenshots'
enabled = true
```

各 Linux 環境で ~/screenshots がそれぞれの保存先を指すように、必要に応じてシンボリックリンクを用意する。アプリは Linux 側のリンクを作成しない。CLI が ~ を展開しない場合は共通の絶対パスを使う。

- [[destinations]] は追加可能。name と転送先は有効な保存先ごとに一意にする。同じ共有先を別名で二重に指定しない。enabled は省略時 true。最低1つは有効にする。
- windows はドライブパスまたは UNC パス（例 `'\\nas\share\screenshots'`）。出力先は初回コピー時に作成する。監視元と出力先は別の場所にする。認証には Windows の既存の共有接続を利用する。
- [clipboard] の format は `{filename}` を拡張子込みの共通ファイル名で置換する。例は `'{filename}'`、`'/home/kshu/screenshots/{filename}'`、`'@~/screenshots/{filename}'`。Windows 環境変数も展開する。enabled = false で自動更新を止められる。
- 最初の保存先で転送に成功した時点でクリップボードを更新する。ほかの保存先ではまだ読めない場合がある。遅れて成功した転送で同じ画像や古い画像のパスを再度書き込むことはない。
- 旧形式の windows、linux、clipboard を含む単一保存先の設定も読み込める。新旧の形式は混在させない。
- sync.local.toml があれば起動時に sync.toml より優先する。ファイル全体を読み、マージしない。新しく作った場合は再起動する。別名の設定は `.\bin\ScreenshotSync.exe C:\path\custom.toml` のように指定できる。
- [[sources]] は複数指定できる。folder は既存フォルダ、patterns は大文字小文字を区別しないファイル名パターンの配列。直下の PNG、JPEG、WebP に限定する。Downloads では拡張機能名を確認せずファイル名だけで判定する。必要に応じて条件を絞る。

## 画像をクリップボードに残す場合

`[clipboard]` に `mode = 'private'` と `enabled = true` を指定する。AutoHotkey v2（Scoop または Program Files の 64 ビット版）が必要。Screenshot Sync が PastePath.ahk を起動し、終了時に閉じる。既定の `mode = 'system'` は従来どおりクリップボードを更新する。

| 操作 | private モードの動作 |
|---|---|
| Ctrl+V | アプリの通常動作。スクリーンショットの画像はそのまま残る |
| Ctrl+Shift+V | Windows Terminal、nvim-qt、Neovide で画像がクリップボードにあるときだけ、転送済みパスを入力。テキストの場合は通常動作 |
| Ctrl+Alt+V | 全アプリで直近の転送済みパスを入力。アプリ固有の同じショートカットより優先する |

パスは Enter を押さず文字列として入力する。転送待ち、再起動直後、クリップボードの画像が変わった場合は古いパスの代わりに通知を出す。Ctrl+Shift+V を押したときだけ、クリップボードと直近の転送元のサイズ・RGB 画素を照合する。同じ画像なら更新番号が変わっても入力できる。元ファイルを移動した場合やクリップボードの画像が異なる場合、Ctrl+Alt+V で直近のパスを入力できる。トレイの Copy last は明示的にクリップボードを上書きする。

### 元の名前と相対パスを共有する例

SCP の path に Linux のホームディレクトリを指定し、監視元ごとに以下のように設定する。

```toml
[clipboard]
enabled = true
mode = 'private'
format = '~/{filename}'

[[destinations]]
name = 'linux2'
type = 'scp'
host = 'linux2'
path = '/home/kshu'
enabled = true

[[sources]]
folder = '%USERPROFILE%\Pictures\Screenshots'
preserve_name = true
subfolder = 'Pictures/Screenshots'
patterns = ['*.png', '*.jpg', '*.jpeg', '*.webp']

[[sources]]
folder = '%USERPROFILE%\Downloads'
preserve_name = true
subfolder = 'Downloads'
patterns = ['screenshot-*.png', 'Screenshot *.png', 'screencapture-*.png', 'FireShot Capture*.png']
```

preserve_name は既定で false。subfolder は保存先の下の相対ディレクトリで、既定は空。指定すると {filename} にもこの相対パスが付く。元の名前を保持する場合は同名で内容が異なるファイルを上書きしない。キュー内部では元の名前とは別に一意の ID を使う。

~ は貼り付け先で展開される必要がある。CLI エージェント用の文字列は引用符なしで入力する。シェルで実行する場合は空白や特殊文字に合わせて引用すること。たとえば Bash では `"$HOME/Pictures/Screenshots/スクリーンショット 2026-12-29 001234.png"` を使える。

## 転送方式

| type | 必須項目 | 動作 |
|---|---|---|
| local（省略時） | windows | 従来のファイルコピー。UNC やマウント済みドライブも利用可能 |
| smb | windows | local と同じ Windows のコピー処理。既存のネットワークドライブにも使える |
| scp | host, path | Windows OpenSSH を利用して Linux に転送。ドライブのマウントは不要 |

```toml
[[destinations]]
name = 'lab-share'
type = 'smb'
windows = 'Z:\screenshots'
enabled = true

[[destinations]]
name = 'remote'
type = 'scp'
host = 'linux2'
path = '/home/kshu/screenshots'
enabled = true
```

SCP の host は SSH 設定の別名、ホスト名、または user@host を指定する。ポートや踏み台は Windows の ~/.ssh/config に記載する。path は Linux 上の絶対パスを使用する。文字・数字・ハイフン・下線・ドットと区切りのスラッシュが使える。空白、~、.. による親ディレクトリ参照は使えない。

### SCP の初回設定と診断

転送先ごとに `legacy_scp = true` を指定すると、Secure Copy Protocol（SCP）の従来方式（`scp -O`）で一時ファイルを送る。既定は false。従来方式には接続先にも `scp` が必要。

Windows OpenSSH 9 以降、接続先の SFTP と SSH コマンド実行環境、GNU mv、cmp が必要。トレイと同じ Windows ユーザーの ssh-agent に鍵を登録し、接続先のホスト鍵を確認して known_hosts に登録しておく。以下で非対話接続を確認できる。

```powershell
ssh-add -l
ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o ClearAllForwardings=yes linux2 true
```

Windows 標準の ssh.exe で保存先を作成し、scp.exe で .part に転送してから ssh.exe でファイル名を確定する。接続タイムアウトは10秒、各コマンドは最大120秒。パスワード入力、未知のホスト鍵の自動承認、エージェント転送、ポート転送は無効。SSH の別名が指すホストを変更すると保留中の画像も新しい接続先に送られるので注意する。

同名の画像がある場合は内容が一致したときだけ成功とする。接続断や内容の不一致で Linux 側に .part が残ることがある。再試行時は同じ一時ファイル名を使う。転送に失敗した場合は View log で確認する。

## 通知領域のアイコンとオフライン時の動作

青いカメラに黄色の印があるときは転送を再試行中。赤は再試行を打ち切った転送、設定の読み込み失敗、監視エラーなどを示す。赤の印はログを確認し、問題を解消して Reload settings を実行するまで残る。通常表示はマウントの疎通を保証しない。接続は転送時にだけ確認する。

## 永続キューと再試行

設定ファイルの先頭に以下を置く。省略時も同じ値になる。sync.local.toml がある場合はそちらに記載する。

```toml
[retry]
enabled = true
persistent = true
initial_interval_seconds = 1
max_interval_seconds = 300
max_age_days = 7
```

| キー | 意味 |
|---|---|
| enabled | false なら失敗後の再試行を行わない |
| persistent | true なら撮影時の画像と未転送先をディスクに保存する。false では元画像を直接読み、終了時に待ち行列を破棄する |
| initial_interval_seconds | 初回の再試行までの秒数。1 以上 |
| max_interval_seconds | 待ち時間の上限。初回以上、86400 秒以下 |
| max_age_days | 検知時から数えた保存日数。1〜3650 の整数。撮影元や転送済みの画像は削除しない |

失敗した時点から 1、2、4、8 秒のように倍増し、上限に達したら一定間隔になる。例えば毎分再試行するには両方の秒数を 60 にする。保存先ごとに独立して処理する。Windows がエラーを返すまでの待ち時間は別途かかる。自動再マウントは行わない。スリープ中も保存期間は経過し、復帰後に期限と再試行時刻を確認する。

永続化先は `%LOCALAPPDATA%\ScreenshotSync\queue\<設定ファイル別のID>\`。画像の一時コピー（.bin、暗号化なし）と未転送先の記録（.json）を保存する。保留中の画像と同程度の空き容量が必要。トレイにマウスを合わせると保存先ごとの未完了件数の合計が表示される。

- 書き込み完了後、ローカルに一時コピーができてから配信する。以後は元画像を移動・削除しても配信される。ローカルで読み込めなかった画像や一時保存に失敗した画像は再起動後に復元できない。
- 全保存先で完了、再試行打ち切り、期限切れのいずれかでキューから取り除く。期限切れの確認はアプリの動作中に行う。転送中の処理は完了を待つ。期限切れはログで確認できる。
- 同じ設定ファイルを使って起動すると未転送先だけに再送する。名前と転送先（Windows パス、または SCP の host と path）が一致する有効な保存先だけが対象。SCP の接続先は大文字小文字も区別する。保存先を無効化・変更した場合は元の設定に戻すまで保留する。ドライブ文字の割り当てが変わる環境では UNC パスを推奨する。
- 設定ファイルのパスを変更した場合や persistent を false にした場合は元のキューの再送と期限処理が止まる。元の設定で再開できる。
- アプリ再起動や設定再読み込みで復元した画像、検知から1分以上経過した画像はクリップボードを自動更新しない。

## 通知領域の右クリックメニュー

- Destinations で保存先ごとの状態を見る。
- Copy last (template) で直近の転送成功分をテンプレートに従って再コピーする。
- Edit で編集し、保存後に Reload settings を選ぶ。転送中や一時保存中は変更できない。永続化済みで再試行を待っている間は変更できる。読み込み失敗時は直前の設定を維持する。
- View log でエラーを確認する。保存場所は `%LOCALAPPDATA%\ScreenshotSync\sync.log`。監視エラーが出た場合は Reload settings で監視を再開する。

作成、リネーム、更新の通知が約600ミリ秒途切れてからコピーする。既存画像を編集した場合も新しい名前で転送する。転送中は .part に書き、完了後にリネームする。停止中の画像や通知の取りこぼしは遡って同期しない。
