# NovelAI V5 Ultimate Prompt Studio

SwiftUI ネイティブ iOS アプリ（iOS/iPadOS 17.0+、iPhone/iPad ユニバーサル、日本語UI、ダーク/ライト対応）。
Bundle ID: `app.novelai.promptstudio` / Version: 1.0.0 (1)

## 機能
- タグギャラリー: カード表示（英語タグ・日本語訳・投稿件数）、日英リアルタイム検索、カテゴリー絞り込み（件数表示）、
  投稿件数/名前/新着/お気に入り順、タップでコピー、長押しで詳細、お気に入り、閲覧履歴、ランダム提案、iPad複数列
- タグ詳細: 日本語解説、関連/類似タグ、取得元・最終更新、V5 Full/Curated別検証記録（状態・メモ・日時・強調数値）
- プロンプトビルダー: ポジ/ネガ切替、並び替え、数値強調（`1.5::tag::` / 負値）、アンダースコア切替、
  品質/ネガティブ固定チャンク、キャラクター/構図/画風プリセット、重複検出、保存、ワンタップコピー、JSONインポート/エクスポート
- 成人向け分類の表示/非表示（既定OFF、通常カテゴリーと分離）
- タグ更新: 手動/起動時自動確認、差分マージ、端末内キャッシュ、オフライン利用、新着一覧、更新履歴、最終確認日時。
  更新してもお気に入り・プリセット・検証記録は保持される（別ストア管理）。

## タグデータ
`Resources/tags.json.gz`（23,000件）を同梱し、起動時にgzip展開して初回から利用可能。
形式は `{"meta":{...},"tags":[...]}`（配列形式も可）。各要素は snake_case
（name / ja / description_ja / post_count / category / subcategory / related / similar / source / updated_at 等）。
出典: Danbooru API（タグ名・投稿件数等の事実メタデータ、wiki本文は不使用）、
日本語訳 p1atdev/danbooru-ja-tag-pair-20241015（CC0-1.0、17,890件）＋独自補完、解説は独自テンプレート。
tags.latent.moe は出典参照のみで一括取得していない。検証状況は全件未検証。

## ビルド（GitHub Actions / IPA）
`.github/workflows/build.yml`（macos-15）で unsigned ビルド → `ldid -S`（エンタイトルメントなし）→
`packages/PromptStudio_1.0.0.ipa`。TrollStore専用機能・private entitlementは不使用（通常IPA）。
ローカル: `bash ./build.sh`（Xcode + ldid 必須）。ワークフローファイルはコネクタで書き込めない場合があるため、
リポジトリへは手動追加が必要なことがある。

## 未検証
- 実機（iPhone 13 Pro / iPad Pro M1, iOS 17.0）での起動・操作、gzip展開、23,000件検索性能は未検証。
- 更新先URLの実エンドポイントは未設定（スタブ）。

<!-- retrigger build 2026-12-25 -->

<!-- retrigger build 2 2026-12-25 -->
