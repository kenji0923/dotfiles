# CorvusSKK の単語・削除共有

作業用の userdict.txt は各マシンの %APPDATA%\CorvusSKK に置く。
OneDrive にはマシンごとに別のコピーと操作記録を公開する。
候補の優先順位は各マシンで学習し、単語の追加・削除・再登録を共有する。

## 削除と再登録の規則

普段の CorvusSKK の候補削除と単語登録を使う。専用画面は不要。

- 削除した「読み・候補」の組を操作記録として残す。注釈が違っても同じ候補として扱う。
- 他マシンの古いコピー、通常辞書、辞書サーバーに残っていても、削除済み候補は表示しない。
- 削除を反映した状態で検索し、同じ候補を登録し直すと、その削除を取り消す記録を作る。
- 候補順の学習や古いファイルの到着だけでは、削除を取り消さない。
- 前後関係はファイル更新日時やマシンの時計では決めない。
  再登録が認識している削除だけを取り消す。同時操作やオフライン中の操作で、
  まだ認識していない削除が到着した場合は、その削除を優先する。
  同期後に登録し直せば再び使える。
- 削除と再登録を5分以内に続けても、操作時にそれぞれを記録するため取りこぼさない。

辞書ファイルの定期比較だけでは、同期間隔の途中に起きた削除・再登録を区別できない。
このため CorvusSKK 3.2.3 の Lua フックで操作の差分を記録し、定期処理で共有する。
削除前から開いていた候補一覧の選択は再登録にしない。
削除済み語を登録し直すときは、改めて変換を開始して通常の単語登録を行う。
本体は候補選択と登録を同じ通知で伝えるため、直前の検索結果と認識済み削除を照合する。

他マシンの作業用 userdict.txt に残る古い行は外部から書き換えず、
検索時と共有コピーの生成時に除外する。削除対象以外の学習や設定を保持する。
外部エディターによる userdict.txt の直接編集は削除・再登録の通知対象外。
過去のバックアップだけから、導入前の削除を推測することはできない。

## 各マシンへの導入・更新

Python 3.10 以降と CorvusSKK が必要。
この版は CorvusSKK 3.2.3 の公式ソースと実機で確認している。
他マシンも含めて、以下を通常の Windows PowerShell で一度実行する。
以前の版を導入済みのマシンも、同じコマンドで更新する。

CorvusSKK に入力していない状態で実行する。
設定更新のため、辞書管理プロセスを保存・終了して再起動する。

~~~powershell
powershell.exe -NoProfile -File .\setup\install.ps1 -Component WordSync
~~~

共有フォルダーが異なる場合は -SharedRoot 引数で指定する。以下の詳細オプションは script/corvusskk-sync/Install.ps1 を直接実行する場合に使う。
-NoSchedule はタスクの新規登録を省略する。
-CheckOnly を付けると、導入ファイル・実行環境・設定の確認だけを行い、
辞書・辞書管理プロセス・同期タスクは変更しない。
版3以降の事前確認は Python ファイルを直接起動する。
Windows PowerShell 5.1 の引用符処理に依存するコード文字列は渡さない。
パッケージ化されたアプリ内の端末では AppData が別の場所へ転送される場合があるため、
インストーラーはその環境での実行を停止する。

初回は競合コピーとバックアップを統合し、OneDrive へのリンクを名前を変えて残して、
作業用フォルダーをローカルの実フォルダーに置き換える。
元の共有ファイルや競合コピーは削除しない。
全体がゼロで埋まった競合コピーや、文字として読めない・形式が壊れた過去のコピーは、
読み取った内容を recovered.txt.rejected に退避し、正常なコピーの統合を続ける。
除外ファイルの名前・理由・内容の照合値・退避先を recovered.txt.report.json に記録する。
元ファイルは削除しない。使用中の userdict.txt 自体が壊れている場合、
正常な復旧元が一つもない場合、ファイルの読み取りに失敗した場合は切り替えを止める。
インストーラーと処理本体の更新が揃うまで、辞書管理プロセスの停止は行わない。
既存版の更新時も、ローカル辞書・設定・スクリプトを backups\upgrade-日時 に退避する。

既存のローカル init.lua は init.before-word-sync.lua に保存し、
その内容を読み込んだ後で同期用フックを追加する。
既存ファイルがなければ CorvusSKK 付属の init.lua を読み込む。

未更新のマシンには削除を反映できない。status.json の legacy_peer_count は、
マシン別の共有コピーがあるがこの版への更新を確認できないマシン数を表す。
従来の共有 userdict.txt を使うマシンはこの数に含まれない。

## 保存場所

| 用途 | 保存場所 |
| --- | --- |
| 作業用辞書 | %APPDATA%\CorvusSKK\userdict.txt |
| 他マシンの単語を含む追加辞書 | %APPDATA%\CorvusSKK\skkdict.txt |
| Lua フックの読み込み設定 | %APPDATA%\CorvusSKK\init.lua |
| 各マシンの公開コピー | 共有フォルダー\machines\マシン固有名\userdict.txt |
| 共有する削除・再登録記録 | 共有フォルダー\machines\マシン固有名\events |
| スクリプトと同期設定 | %LOCALAPPDATA%\CorvusSKKSync |
| ローカル操作記録 | %LOCALAPPDATA%\CorvusSKKSync\deletions.log |
| 受信済み操作の保管 | %LOCALAPPDATA%\CorvusSKKSync\operations-cache |
| 検索時に使う操作一覧 | %LOCALAPPDATA%\CorvusSKKSync\effective-operations.tsv |
| 元の通常辞書 | %LOCALAPPDATA%\CorvusSKKSync\base-skkdict.txt |
| 移行・更新前の退避一式 | %LOCALAPPDATA%\CorvusSKKSync\backups |
| 最新の同期結果 | %LOCALAPPDATA%\CorvusSKKSync\status.json |

操作記録は削除せず保持する。古い辞書が後から届いても復活しないために必要。
OneDrive 上の操作ファイルが一時的に見えなくなっても、受信済みの記録は保持する。

## 定期処理

Windows のタスク「CorvusSKK-WordSync」がログオン時と5分ごとに実行する。
ログオン中だけ、通常のユーザー権限で動作する。
ローカルの Sync.pyw を pythonw.exe で直接実行するため、黒いウィンドウは開かない。
同期ツールの配布は dotfiles で行い、OneDrive に実行ファイルを配布しない。
更新時は各マシンで Install.ps1 をもう一度実行する。

各マシンは自分の公開コピーと操作記録だけを書き込む。
生成物は一時ファイルへの書き込み完了後に置き換える。
辞書の形式不正、または操作記録で説明できない見出し数の半減はエラーにする。
公式設定画面で通常辞書を再取り込みした場合、その内容を新しい元辞書として採用する。

自分の削除・再登録は直ちに反映する。
他マシンへの反映には OneDrive と送受信両側の定期実行を待つ必要がある
（オンライン時でも双方の待ち時間が最大約5分ずつ加わる）。
オフライン中も手元の辞書と受信済み操作記録を使える。

## 手動確認

~~~powershell
& "$env:LOCALAPPDATA\CorvusSKKSync\Sync.ps1"
Get-Content "$env:LOCALAPPDATA\CorvusSKKSync\status.json"
Get-ScheduledTaskInfo -TaskName CorvusSKK-WordSync
~~~

## 更新を戻す場合

まず同期タスクを無効にし、CorvusSKK の辞書管理プロセスを終了する。
現在の辞書と操作記録もコピーしてから、更新前の退避を戻す。
Lua フックを外すと削除済み候補の抑制もなくなるため、辞書の行を戻すだけでは
同じ状態にはならない。操作記録は退避を含めて残すこと。

## 検証

このソースのフォルダーで実行する。

~~~powershell
python -m unittest discover -v
~~~

送り仮名・注釈・特殊文字・文字の並び順・破損ファイルに加え、
二台の古いコピー、操作の到着順、削除後の再登録、並行する削除、
操作記録の一時欠落、短時間の削除・再登録、古い候補一覧からの選択を検証する。
Windows PowerShell 5.1 による事前確認、空白・日本語を含むパス、
壊れた競合コピーを含む検証用フォルダーでの初回導入も検証する。

仕様の参照:
https://github.com/nathancorvussolis/corvusskk/tree/3.2.3

## WSL の Neovim と skkeleton

Windows と同じ OneDrive の共有先に、WSL ごとに独立した端末 ID で参加する。
対象の辞書は `~/.skk/user_dict/skk-jisyo_skkeleton.utf8`。学習順は各端末で管理する。
個人辞書に残っている変換候補も共有するため、共有先のアカウントを確認してから有効にする。
OneDrive がローカルで読めること、Windows 側で WordSync が稼働し、共有フォルダーに
`machines` があることを確認する。WSL 側で Python 3.10 以降と Deno、dpp の
`vim-skk/skkeleton` を用意する。新しい環境では先に Neovim で `:DppInstall` を実行する。

Neovim を閉じて dotfiles のルートで実行する。パスは環境に合わせて変更する。

~~~bash
python3 -B script/corvusskk-sync/skkeleton_sync.py --install ~/winhome/OneDrive/data/CorvusSKK
~~~

Box などへのリンクはリンク先の内容をローカルにコピーして置き換える。
リンク先には書き込まない。初回の辞書は `~/.local/share/skkeleton-sync/initial.utf8`、
元のリンク先は同じ場所の `previous-link.txt` に保存する。
別の環境にこのディレクトリを丸ごとコピーすると端末 ID が重なるので、各環境で個別に導入する。

起動時、5 分ごと、終了時に非同期で処理する。終了時の処理は WSL の終了で中断する場合がある。
`:SkkSync` で直ちに実行できる。最終成功時の件数と時刻は `status.json` に記録する。
OneDrive がオフラインでも前回の受信結果を使える。個人辞書を直接編集した際の削除は共有しない。
通常の候補選択は削除の取り消しとして扱わず、辞書登録画面から再登録したときにだけ取り消す。
Windows でまだ公開していない端末の候補は次回以降の同期で届く。

skkeleton に公開の削除通知機能がないため、dpp が管理するソースを残したまま、
同期用ディレクトリの runtime に変換と辞書登録のフックを組み込んだコピーを作る。
検証版は skkeleton 770b265。プラグインの更新後は Neovim を閉じ、
`python3 -B script/corvusskk-sync/skkeleton_sync.py --refresh-runtime` で更新する。
フックを挿入できない版では処理を止める。

同期を停止するには Neovim を閉じ、終了時の同期が終わってから
`~/.local/share/skkeleton-sync` を別名に退避する。ローカルの辞書はそのまま使える。
共有先のコピーと操作履歴は自動削除しない。元のリンクに戻す場合は、その後の学習を失わないよう
現在の辞書も別名で保存してから `previous-link.txt` に記録したリンク先を確認する。
