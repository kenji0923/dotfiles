# Android で linux2 のトンネルを使う

Windows 版と同じ [tunnels.toml](../ssh-tray/tunnels.toml) を読む。
`linux2` を選ぶと、Secure Shell（SSH）接続 1 本で
`127.0.0.1:1080` の SOCKS5 プロキシと 8000〜8007 番のローカル転送をまとめて開く。
Firefox には SOCKS5、ホスト `127.0.0.1`、ポート `1080` を指定する。
端末全体のプロキシ設定は変更しない。

## 初回設定

F-Droid 版 Termux と同じ配布元の [Termux:Tasker](https://github.com/termux/termux-tasker)、
および Tasker を使う。Tasker に `com.termux.permission.RUN_COMMAND` を許可する。
`allow-external-apps` の有効化は不要。仮想プライベートネットワーク（VPN）で
Harvard に接続し、Termux の Bash で次を実行する。

```bash
cd ~/.dotfiles
git pull --ff-only
bash setup/install.sh --distro android --site personal --tunnels
ssh-add -l
ssh -o BatchMode=yes -x linux2 true
~/.termux/tasker/tunnels up
~/.termux/tasker/tunnels status
```

初回接続は事前に `ssh linux2` でホスト鍵を確認する。
鍵が未登録なら Termux で `ssh-add` を実行する。秘密鍵は端末内で管理する。
`--tunnels` は Python 3.11 以上と net-tools を使う。
`--dry-run` で事前確認できる。既存ファイルは保持し、`--backup` なら番号付きで退避する。
同じリポジトリを使う限り、更新後は `~/.termux/tasker/tunnels restart` で反映できる。

## Tasker への取り込み

1. [SSH-Tunnels.prj.xml](./SSH-Tunnels.prj.xml) を Android の Download に保存する。
   Termux に共有ストレージの権限があれば、次のコマンドでもコピーできる。
   ```bash
   cp ~/.dotfiles/script/ssh-termux/SSH-Tunnels.prj.xml ~/storage/downloads/
   ```
2. Tasker の下端にあるホームのプロジェクトタブを長押しし、インポートからファイルを選ぶ。
   以前の動作確認用プロファイルは重複実行しないようオフにする。
3. タスク一覧の **SSH Profiles** を実行する。初期選択は `linux2`。
   選択を保存すると接続中の設定も反映される。必要ならホーム画面にこのタスクのショートカットを置く。
4. Cisco を切断、再接続し、**SSH Status** と Firefox で動作を確認する。
   `running` は SSH プロセスが動作中という意味で、転送先サービスの応答までは確認しない。

| Tasker のプロファイル | 動作 |
| --- | --- |
| SSH VPN | VPN 接続の 2 秒後に `up`、切断時に `down` |
| SSH Screen Off | VPN 接続中の画面消灯で `screen-off`。60 秒後に停止 |
| SSH Unlock | VPN 接続中のロック解除で `resume`。停止予約を取り消すか再接続 |

画面消灯後も維持するには **SSH Screen Off** だけを無効にする。
**SSH Pause** は次の VPN 接続までロック解除時の再開を抑止する。
手動で再開するには **SSH Restart** を使う。
Android が Termux やエージェントを終了した場合は Termux を開き、鍵を再登録してから再開する。
常時のスリープ抑止は行わない。

### 手動で設定する場合

インポートできない場合は、既存の Tasker の「VPN Connected」状態に開始タスクと終了タスクを追加する。
どちらもプラグインの Termux:Tasker で Executable を `tunnels` にし、
Arguments に開始は `up`、終了は `down` を指定する。開始時はその前に 2 秒待つ。
端末セッションはオフ、結果待ちはオン、タイムアウトは 15 秒。
状態の確認には `status` の後にテキスト/画像ダイアログで `%stdout` を表示する。
プロファイルの変更は Termux で `~/.termux/tasker/tunnels choose` でも行える。
空の選択を保存するには `~/.termux/tasker/tunnels select` を実行する。

## 判定と再接続

- 端末の選択状態は `~/.termux/tunnels/selected` に保存する。Windows の `autostart` は使わない。
- 実機で確認した `ifconfig` の全出力から `tun0` のアドレスを取得する。
  既定の `10.15.128.0/19` は観測した範囲で、Harvard 固有の保証はない。
  別の VPN で同じ範囲を使う場合も一致する。接続先の認証には登録済みホスト鍵を使用する。
  範囲を変更するには `~/.termux/tunnels/networks` に許可する範囲を 1 行に 1 つ書く。
- 起動・再試行時と稼働中 60 秒ごとにアドレスを確認する。VPN 切断イベントがなくても
  不一致なら停止する。VPN 未接続時は監視プロセスを常駐させない。
- 1 ポートでも待受に失敗するとプロファイル全体を停止する。再接続は `reconnect = true`
  （既定）で 5、10、30、60 秒の間隔。1 分間稼働したら間隔を戻す。
  鍵がなければ対話入力を待たずに停止する。
- `~/.termux/tunnels/linux2.log` が接続ログ、`manager.log` が管理プロセスのログ。
  Windows と同様に `~/.ssh/config` の転送も継承するので重複指定を避ける。
  ローカルの待受には同じ端末の他アプリからも接続できる場合がある。

テストはリポジトリのルートで `python3 -B script/ssh-termux/test_tunnels.py` を実行する。
Linux の一時ホームと模擬コマンドで動作し、外部ホストには接続しない。
