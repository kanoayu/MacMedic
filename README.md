# MacMedic 🩺✨

**MacMedic v3.0 "Liquid Pulse"** は、macOS 13 Ventura 〜 macOS 27 Golden Gate に対応したネイティブ総合メンテナンス＆ハードウェア診断ユーティリティです。

![Platform](https://img.shields.io/badge/macOS-13.0%2B-blue)
![Arch](https://img.shields.io/badge/Universal-arm64%20%7C%20x86__64-success)
![License](https://img.shields.io/badge/License-MIT-green)

## 主な機能

- **⚡ 高速ディープキャッシュ・一時ファイル削除**: ネイティブ並列計測により瞬時に不要容量を可視化し、`$TMPDIR`・Darwin Per-User Cache・ブラウザ深部キャッシュ・ログをロック解除付きで徹底クリーンアップ。
- **🔐 Touch ID パスワードレス特権処理**: 初回セットアップのみで、システム領域のキャッシュ削除・残存ファイル整理・メモリ解放・DNSフラッシュを Touch ID だけで安全に実行。
- **🧹 アンインストール済みアプリの残存ファイル削除**: 孤立した `LaunchAgents` / `LaunchDaemons` や不要コンテナ・設定残骸を高確度判定＆保護リスト付きで安全整理。
- **🗑 完全アンインストーラー & 💻 Intel専用アプリ検出**: 関連ファイルごとの完全削除と、Mach-O 直接解析による `x86_64` 専用アプリの爆速抽出。
- **🔄 App Store 外アプリの自動更新**: Sparkle / Electron / Homebrew Cask 対応アプリを Ed25519・SHA-512・Apple `codesign` Team ID 検証付きで一括更新。
- **💾 S.M.A.R.T. ストレージ診断 & 🔋 バッテリー健康度診断**: SSD寿命残量・TBW・I/Oエラー統計と、バッテリー最大容量・設計容量比較・サイクル寿命・給電出力を詳細診断。
- **💿 macOS インストーラー取得 & 起動USB作成**: Apple 公式カタログから最新マイナービルドを動的検出し、`InstallAssistant.pkg` 取得展開と `createinstallmedia` を実行。

## ビルド方法

外部依存ライブラリはありません。Xcode 16 以降でそのままユニバーサルビルドできます。

```bash
xcodebuild -project MacMedic.xcodeproj -scheme MacMedic -configuration Release ARCHS="x86_64 arm64" ONLY_ACTIVE_ARCH=NO build
```

## ライセンス

[MIT License](./LICENSE) — Copyright (c) 2026 kanoayu
