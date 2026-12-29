# SSH Tray

Windows の通知領域から、プロファイルごとに Windows OpenSSH の ssh.exe を管理する。
通常の SSH セッションには干渉しない。

## 初回起動

PowerShell で実行する。

```powershell
Set-Location "$HOME\.dotfiles\script\ssh-tray"
.\Build.ps1 -Test
.\bin\SshTray.exe
```

.NET 10 SDK がある場合は .NET 10 Windows Desktop 向けに発行する。
SDK がない場合や `-Framework` 指定時は Windows 付属の 64 bit .NET Framework コンパイラでビルドする。
ビルドし直す前にトレイの Exit で終了する。テストも選択したランタイムで実行し、
ssh -G と模擬プロセスで動作を確認する。実ホストへの接続は行わない。

- ログオン時に起動するには `.\Startup.ps1` を実行。解除は `.\Startup.ps1 -Remove`。
- アプリの起動時に接続するプロファイルだけ `autostart = true` にする。
- 別の設定を使う場合は `.\bin\SshTray.exe C:\path\private.toml` のように指定する。多重起動は不可。

## アイコンとエディタ

青いトンネルのアイコンに、接続中は緑、接続処理・再試行中は黄、エラー時は赤の印が付く。
.NET Framework 版の高 DPI 設定には、実行ファイルの隣の `SshTray.exe.config` も必要。

Edit tunnels.toml と View log では、起動時に引き継いだ環境変数
`SSH_TRAY_EDITOR` → `VISUAL` → `EDITOR` の順で最初の指定を使う。
指定がなければ PATH 上の nvim.exe を探し、見つからなければメモ帳を使う。
実行ファイルにオプションを付けることもできる。空白入りのパスは二重引用符で囲む。
シェルを経由せず、末尾に対象ファイル名を追加する。例として PowerShell から今回だけ指定する場合は以下。

```powershell
$env:SSH_TRAY_EDITOR = 'nvim.exe -u NONE'
.\bin\SshTray.exe
```

## linux2 の接続

現在の tunnels.toml では linux2 は起動時に接続し、SOCKS 1080 とローカル転送 8000〜8007 を開始する。
通常の SSH 接続でも同じポートを開かないように、転送は tunnels.toml だけに記載する。
接続先や HostKeyAlias は Windows の ~/.ssh/config を参照する（[deploy.ps1](../../ssh/deploy.ps1)）。
LAN 判定には WSL の nc と timeout が必要。

初回は PowerShell から `ssh -o ClearAllForwardings=yes linux2` で接続する。
表示されたホスト鍵の指紋をサーバー管理者などの信頼できる情報と照合してから登録する。
トレイに Verify host key が表示された場合は、サブメニューの Verify host key in terminal からも確認できる。
鍵が変わっていた場合は接続を止め、変更理由を確認する。登録後は Reconnect で再試行。
常駐中の認証は鍵や ssh-agent による非対話認証が必要。

## 操作と設定

アイコンをクリックし、プロファイル名でオン・オフ。右端の矢印から再接続やログ表示ができる。
チェックは接続を維持したい状態を示す。接続時間や次回試行の残り時間はメニューを開いた時点の値。
Connected は OpenSSH がセッションに入ったことを示す。転送先のサービスの応答までは確認しない。
ログは `%LOCALAPPDATA%\SshTray\logs` にプロファイルごとに保存し、512 KiB を超えると一世代残す。

Edit tunnels.toml から編集し保存する。約1秒で反映され、構文エラー時は直前の設定を維持する。
接続先や転送の変更時は対象だけ再起動する。既存プロファイルの手動オン・オフはアプリ終了まで保持する。
SSH 設定自体の変更は Reconnect で反映する。
Restart はアプリを終了して同じ設定ファイルで起動し直す。全トンネルが一度切断され、autostart が true のものだけ再接続する。

```toml
[lab]
host = "gateway"
autostart = false
reconnect = true
dynamic = ["127.0.0.1:1080"]
local = [
  "127.0.0.1:8888:localhost:8888",
  "127.0.0.1:8080:localhost:80",
]
remote = ["127.0.0.1:9000:localhost:9000"]
```

- dynamic は SOCKS。使用するアプリ側で SOCKS5 の接続先を 127.0.0.1:1080 に設定する。Windows のプロキシ設定は変更しない。
- local は手元、remote は SSH サーバー側で待ち受ける。例の remote はサーバーの 9000 番から手元の 9000 番へ転送する。
- 最小限の TOML 構文に対応。セクション名は英数字、ハイフン、下線。値は真偽値、二重引用符の単純な文字列、文字列配列。コメントは # から。エスケープや IPv6 リテラルは非対応。
- TOML の待受アドレスは 127.0.0.1（省略時も同じ）または localhost。SSH 設定の転送は常に継承する。
  TOML 側に転送を一つも書かないときだけ、意図を示すため `use_ssh_config_forwards = true` が必要。継承先に転送があるかは検証しない。
- 既定は autostart が false、reconnect が true。再試行間隔は 3、5、10、30、60 秒で頭打ち。60 秒間接続が続くとリセットする。
  再接続が有効な場合、スリープ復帰時は再接続し、ネットワーク復旧時は待機中の再試行を早める。
  手動オフで停止。アプリ終了時には管理する SSH プロセスを終了する。
