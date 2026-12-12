# 月間レポート 生成失敗（Validatorの過剰な不合格）の修正（Sprint 2 フォローアップ6）

## Context

元プラン: `plans/monetization-phase-2-revised-handoff-md-rosy-newell.md` の Sprint 2。FU1〜5 に続く FU6。既存ブランチ `feature/sprint-2-monthly-report`（PR未作成）で継続。

症状: 再生成すると「レポートの生成に失敗しました」と表示される。

原因（開発ログと実際のAI出力で特定済み）:
- OpenAI の呼び出しは成功（status=200）しているが、返ったJSONを `MonthlyReportContentValidator` が不合格（nil）にして保存しない。
- AI が `serve_receive` セクションを省略したのに、`practice_menu` の各項目へ `category: "technique"` を付けて返した。
- FU3 の規則「`category` と5件上限は `serve_receive` セクションがある出力にだけ許可」により、セクション省略＋category付きの出力は全体が不合格になる。
  （再現: 「serve_receive無し＋category付き」→ nil、「無し＋categoryなし」→ OK、「有り＋category付き」→ OK）
- FU5 のプロンプト強化でAIが `serve_receive` を省略しやすくなった可能性がある（AI出力はぶれるため確証はない）。

## 方針

- 「サーブ・レシーブのある月」（Generator が `serve_receive_month: true` で渡す）では、AI が `serve_receive` セクションを省略しても、
  練習提案の `category` と最大5件・合計60分以内を許可し、出力全体を不合格にしない。
- プロンプトで `serve_receive` を必ず出力させる（根本対策）。Validator の寛容化は、AIが省略した場合の保険。
- 技術のみの月の挙動は変えない（`category` ありは従来どおり不合格、上限3件）。

## 変更内容

### A. Validator（`MonthlyReportContentValidator`）
- 練習提案の許可条件を「`serve_receive` セクションがある」から「`serve_receive` セクションがある、または `serve_receive_month` が true」に変更
  （件数上限 1〜5、`category` の許可、`minutes` 合計60以内のすべて）。
- `serve_receive` セクションが省略された場合は、出力に `serve_receive` キーを含めない（従来どおり）。

### B. プロンプト（`SERVE_RECEIVE_PROMPT`）
- 「`serve_receive` は必ず出力する。該当する内容が無い場合は highlights / issues を空配列にする」を追加。
  `SYSTEM_PROMPT`（技術のみの月）は変更しない。

### C. spec
- Validator:
  - `serve_receive_month: true` で、セクション省略＋category付き＋最大5件 → 合格（`serve_receive` キーは出力に含まれない）。
  - `serve_receive_month: true` で、セクション省略でも6件・合計61分・不正な category → 不合格（上限は守る）。
  - `serve_receive_month: false`（技術のみの月）で、セクション省略＋category付き → 不合格のまま（回帰）。
- Generator: サーブ・レシーブのある月で AI が `serve_receive` を省略した出力でも `:generated` になり保存される。
  追加プロンプトに「必ず出力する」が含まれる。技術のみの月のプロンプトは `SYSTEM_PROMPT` と完全一致のまま。

## 検証
1. `bundle exec rspec && bundle exec rubocop --parallel` が緑。
2. 実OpenAIでの出力はユーザーが dev で再生成して確認する（未検証事項）: 生成が失敗しない／サーブ・レシーブ欄が出る。

## 進め方
- 既存ブランチで継続。本プランも実装コミットと一緒にコミット。PR作成はユーザーの指示後。
- DBマイグレーションなし。入力は変わらないため保存済みレポートへの影響なし。
