# 月間レポート サーブ・レシーブ分析のAI文章への反映（Sprint 2 フォローアップ3）

## Context

元プラン: `plans/monetization-phase-2-revised-handoff-md-rosy-newell.md` の「Sprint 2 — 月間レポート＋根拠付き練習提案」
（`feature/sprint-2-monthly-report`、PR未作成）。`atomic-herding-nautilus.md`（FU1）、`enchanted-rolling-wall.md`（FU2）に続くFU3。

現状の問題:
- AIへの入力（`MonthlyReportInputBuilder#serve_receive`）には `serve_length` / `serve_patterns` / `receive_patterns` が入っているが、
  プロンプトに活用指示が薄く、AIの文章（良かった点・課題・練習提案）にほぼ反映されない。
- 画面「この月のデータ」は `serve_length` のみ表示。AIが引用し得る `serve_patterns` / `receive_patterns` は画面に出ない
  （「練習提案の根拠と画面上の数値が矛盾しない」という完了条件に反する）。

## 方針

**生成は分けない**（1ボタン・1回のAI呼び出し・DBスキーマ変更なし）。出力をセクション化し、表示も分ける。
**技術別レポートの品質を守るため、プロンプトは出し分ける**（サーブ・レシーブのデータがある月だけ追加ルールを差し込む）。

- 技術分析のみの月（`data[:serve_receive]` が nil）は、**プロンプト文字列・入力JSONとも現状と完全に同一**にする。
  → 技術別レポートの品質は変わらない。
- 同じ月に技術分析の試合とサーブ・レシーブの試合が混在する月は存在し得る。その月は両セクションを出す。
- サーブ・レシーブのみの月は、技術別の `highlights` / `issues` は空配列で許容する。

## 変更内容

### A. 入力（`MonthlyReportInputBuilder`）
- `serve_receive` に「失点の多いパターン」を追加（課題・練習提案の根拠用）。`serve_patterns` / `receive_patterns` は現状の「得点の多い順 上位3」のまま。
  失点側は `lost_score` 降順の上位3（`slim` で `label / score / lost_score / rate` のみ）。
- **回転別の集計 `serve_spins` を追加**（苦手な回転の種類を特定するため）。
  `ServeReceiveAnalyzer` に `serve_spin_stats` を新設し、回転5種（下回転・上回転・ナックル・順横回転・逆横回転）ごとの
  `label / score / lost_score / rate` を返す。複数回転を選んだポイントは**各回転にそれぞれ数える**
  （単体の傾向を見やすくするため。画面・プロンプトに「複数回転のポイントは重複して数える」旨を明記）。
  現行の組み合わせ別（長さ+回転+3球目）は分母が小さくなりやすいので、回転単体の傾向はこちらを使う。
- 技術のみの月は `serve_receive: nil` のままで入力Hashが変わらない（fingerprintも変わらない）。
  ※サーブ・レシーブのある月は入力Hashが変わるため、既存の保存済みレポートは1回「更新あり」になる（意図した挙動として許容）。

### B. プロンプト（`MonthlyReportGenerator`）
- 既存 `SYSTEM_PROMPT` は**1文字も変えない**。`SERVE_RECEIVE_PROMPT`（追加分）を定数で新設し、
  `data[:serve_receive]` がある月だけ `SYSTEM_PROMPT + SERVE_RECEIVE_PROMPT` を送る（`system_prompt` メソッドで出し分け）。
- 追加ルールの内容:
  - 出力に `serve_receive: { "highlights": [...最大2件], "issues": [...最大2件] }` を追加する。
  - サーブ・レシーブの数値は `serve_receive` セクションにだけ書く。技術別の `highlights` / `issues` には書かない
    （既存プロンプトの「材料にサーブ/レシーブの得点率」は混在月では上書きして技術別から外す）。
  - 得点率は `score / (score + lost_score)`。対象ポイント数を添える。対象ポイントが少ない（例: 3ポイント未満）パターンは断定しない。
  - 良い点は得点率の高いサーブ長さ・回転・パターン、課題は失点の多いパターンや得点率の低い回転。
    **回転の「種類」別の傾向（例: ナックルの得点率が低い）は書いてよい。**
    回転の質・回転量・コース・相手の対応など、記録に無い「原因」は書かない。
  - `practice_menu` は**サーブ・レシーブのある月だけ最大5件**（技術由来3件＋サーブ・レシーブ由来2件）。
    各項目に `category`（"technique" / "serve_receive"）を付ける。目安時間の合計は60分以内。
    サーブ・レシーブ由来の `reason` はサーブ・レシーブの数値のみ引用し、技術分析の数値と混ぜない。
    技術のみの月は従来どおり1〜3件・category なし（プロンプトも不変）。
  - 「も」「でも」でつなぐ禁止、内部キー名を出力しない、は既存ルールが引き続き有効。

### C. Validator（`MonthlyReportContentValidator`）
- 任意キー `serve_receive`（Hash、`highlights` / `issues` はそれぞれ最大2件・既存の文字数制限）を検証し、あれば整形して返す。
- 旧形式（`serve_receive` キー無し）は従来どおり合格。保存済みレポートとの互換を保つ。
- `practice_menu` の件数上限: `serve_receive` セクションを含む（＝サーブ・レシーブのある月の）出力のみ1〜5件、それ以外は従来の1〜3件。
  `category` は任意（"technique" / "serve_receive" のみ許可。無ければ "technique" 扱い）。`minutes` の合計は60以下。
- `max_completion_tokens` は、サーブ・レシーブのある月のみ 1500 → 2000 に引き上げる（技術のみの月は 1500 のまま）。
- 内部キー名の混入チェック（`INTERNAL_KEY_PATTERN`）を `serve_receive` の文章にも適用。

### D. 画面
- `_serve_receive.html.erb`: サーブ長さ別に加え、回転別（重複して数える旨の注釈付き）、レシーブ（`receive_patterns`）とパターン別（`serve_patterns`、失点の多いパターン）も
  既存の `.mr-bar-row`（ラベル → 数値 → バー）で表示。AIが引用し得る数値をすべて画面に出す。
- `show.html.erb`: 「AIによる振り返り」内に、`content["serve_receive"]` があれば「サーブ・レシーブ」小見出しで
  良かった点・課題を表示（技術別の表示は変更しない）。
  「練習の提案」は `category` があれば「技術」「サーブ・レシーブ」の見出しで分けて表示（無ければ従来どおり一覧）。

### E. spec
- `monthly_report_generator_spec`: **技術のみの月は送信プロンプトが `SYSTEM_PROMPT` と完全一致**（品質保護の回帰テスト）／SRのある月は追加ルールを含む。
- `serve_receive_analyzer_spec`: `serve_spin_stats` が回転別に集計される／複数回転のポイントが各回転に数えられる。
- `monthly_report_input_builder_spec`: 失点上位パターン・回転別が入る／技術のみの月は `serve_receive: nil` で従来のHashと一致。
- `monthly_report_content_validator_spec`: `serve_receive` あり正常／旧形式／件数超過／内部キー混入。
  practice_menu: サーブ・レシーブのある月は5件まで合格・6件は不合格／技術のみは4件で不合格（回帰）／不正な category／minutes合計61で不合格。
- `monthly_reports_spec`（request）: SRのある月でレシーブ・パターン別が表示される／`serve_receive` セクションが表示される／無い月は表示されない。

## 検証
1. `bundle exec rspec && bundle exec rubocop --parallel` が緑。
2. 画面: Playwright で PC / 390px のスクリーンショット、横スクロールが無いこと。使い捨てテストユーザーで確認する（既存ユーザーのデータは変更しない）。
3. **実OpenAIでの出力品質は自動検証できない**。以下はユーザーが dev で再生成して確認する（未検証事項として完了報告に明記）:
   - 技術のみの月: 現状と同等の品質・文体
   - サーブ・レシーブのある月: 文章に反映される／回転の種類別の傾向が書かれ、記録に無い原因（回転の質・コース）が書かれない／練習提案が最大5件・合計60分以内／画面の数値と矛盾しない／分母を混ぜない／不自然なつなぎが無い

## 進め方
- ブランチは現在の `feature/sprint-2-monthly-report` で継続（PR未作成・FU1/FU2と同じ運用）。
- FU1/FU2の未コミット変更を先に1コミットにまとめ（plansファイル2つ含む）、本FUは別コミットにする。
- 本プランも実装コミットと一緒にコミット。PR作成はユーザーの指示後。
- DBマイグレーションなし（本番は `git push heroku main` のみ。dyno再起動不要）。
