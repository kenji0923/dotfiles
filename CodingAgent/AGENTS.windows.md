## Windows での作業環境

- 通常の開発、解析、文書作成は Windows Subsystem for Linux（WSL）で行う。指定がなければ既定のディストリビューションを使い、既存プロジェクトはその所在と作業中の変更を確認してから扱う。
- PowerShell からは `wsl.exe --cd ~ -- bash -lc 'pwd'` などで Linux 側のホームを確認する。新規の作業は Linux 側で行い、作業前に WSL の `~/.codex/AGENTS.md` と対象プロジェクトの指示を読む。すでに WSL 内にいる場合はそのまま作業する。
- 必要なスキルは WSL 側の `~/.agents/skills`、`~/.codex/skills` や対象リポジトリから該当する `SKILL.md` を読み、付属スクリプトもその環境で実行する。設定や認証情報を環境間でコピーしない。
- Windows の設定、Windows 専用アプリの操作、ユーザーが Windows を指定した作業には Windows 側のツールとスキルを使う。WSL が利用できない場合は状況を伝え、作業場所を変更する前に確認する。
