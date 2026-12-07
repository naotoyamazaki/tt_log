# 月間レポート 表示・AI出力の改善（Sprint 2 フォローアップ）

## Context

Sprint 2（`feature/sprint-2-monthly-report`、PR未作成・未コミット）で実装した月間レポートを、ユーザーが実際に生成して
確認したところ、画面とAI出力に改善点が見つかった。同じブランチ上で修正する（PRは作成前のため追加ブランチは切らない）。

ユーザーからの指摘（スクリーンショット: 2026-11 の生成結果）:

| # | 指摘 | 原因（コード上） |
| --- | --- | --- |
| 1 | 「この月のデータ」が文字の羅列で見づらい | `app/views/monthly_reports/_summary.html.erb` が `<ul>` と `<p>` だけ |
| 2 | 「2026-11」と表示される | 入力Hashの `month` が `"%Y-%m"`（`MonthlyReportInputBuilder#summarize`）で、AIがそのまま引用 |
| 3 | 「（receive除く）」を出さない | 入力の `basis` 文言・画面の注釈文・AIの引用に含まれる |
| 4 | 「少ない」は2試合までにしたい | プロンプトが「試合数が少ない月」と曖昧。画面の注意書きも常時表示。3試合を「少ない」と書いていた |
| 5 | 「得点の分散が見られます」がネガティブ | プロンプトに言い回しの指示が無い |
| 6 | 良かった点に戦型・凡ミスを出す意味はあるか | 指示が無いため、データを全部並べている |
| 7 | 課題に「own_errors_comparableがfalse…」と出る | プロンプトに書いた内部キー名をAIがそのまま出力 |
| 8 | 練習の目安時間が長い（単一技術5〜10分、複合15〜30分が妥当） | プロンプトが「5〜120分」。Validatorも5〜120 |

**#6への回答（方針として採用）**: 戦型や凡ミスを「良かった点」に並べる意味は薄い。凡ミスは改善対象なので**課題・練習提案でのみ**扱い、
戦型は**勝ち越した戦型を肯定的に述べる場合のみ**「良かった点」に使う。良かった点の材料は「得点・勝敗・サーブ/レシーブの得点率」に限定する。

併せて、課題欄にも「データ不足です」「上達と断定は避けた方がよい」といったAI自身の注意書きが混ざっていた。
これは課題ではないため、同じプロンプト修正の中で排除する。

デザインは `DESIGN.md`（Linear風ダークテーマ）ではなく、**実際のアプリが使っているライトテーマの `--tt-*` 変数**
（`application.bootstrap.scss:16-31`）に合わせる。既存ページ（成長ダッシュボード等）と見た目を揃えるため。

## 変更内容

### A. 画面「この月のデータ」の再設計

- 新規 `app/assets/stylesheets/monthly_reports.scss`（`application.bootstrap.scss` に `@import "monthly_reports";` を追加）。
  既存の `.section-card` / `.section-title` / `--tt-*` 変数、`.stat-summary-*` の考え方を再利用。クラス名は `mr-` 接頭辞。
- `_summary.html.erb` を以下の小パーシャルに分割（1ファイルを長くしない）:
  - **勝敗タイル**（`_results`）: 完了試合 / 勝 / 敗 / 勝敗不明の4タイル。勝は緑、敗は赤系、不明はグレーの上辺ボーダー。数字は大きく。
    その下に前月比較の1行（前月なしは「比較なし」）。
  - **技術の得点構成比**（`_technique_shares`）: 技術名・横棒（幅=構成比%）・「65%（15/23点）」。注釈は
    「成功率ではなく、自分の全得点に占める割合です」（**receive除くを削除**）。
  - **自分の凡ミス**（`_own_errors`）: 合計回数を大きく表示＋技術別の横棒。記録開始前の試合を除外した旨、前月比較の可否は小さな注釈。
    対象なしは「凡ミスの記録がある試合がありません」。
  - **戦型別の勝敗**（`_opponent_playstyles`）: 戦型名・「2勝1敗」・勝率バー・試合数。戦型未設定の除外件数は注釈。
  - **サーブ・レシーブ**（`_serve_receive`）: 既存の内容を同じバー形式に揃える（ユーザー指摘の4項目以外だが、1つだけ文字羅列で残ると不揃いになるため）。
- レイアウト: PCは技術構成比と凡ミスを2列、スマホは1列。横スクロールなし（390px）。バーは必ず数値テキストも併記（色だけに頼らない）。
- 「試合数が少ない」注意書き（`show.html.erb` の AI欄冒頭）は、少数データの月（下記 `small_sample`）のみ表示。

### B. 入力Hash（`app/services/monthly_report_input_builder.rb`）

- `month`（今月・前月とも）を `"2026年11月"` 形式（`strftime("%Y年%-m月")`）に変更。AIが引用しても自然な表記になる。
- `technique_shares[:basis]` を `"自分の全得点に占める割合"` に変更（receive の語を除去。計算自体は従来どおり receive を除外）。
- `small_sample: analyzable_match_count <= SMALL_SAMPLE_MAX`（定数 `SMALL_SAMPLE_MAX = 2`）を `current` に追加。
  少数かどうかの判定をAIに任せず、コード側で確定させる。
- 影響: fingerprint が変わるため、**生成済みの既存レポートは一度「更新あり」になる**（リリース前でありユーザー本人のdev分のみ。許容）。

### C. プロンプト（`app/services/monthly_report_generator.rb` の `SYSTEM_PROMPT`）

書き換え方針（全文は実装時に確定）:

- **用語**: JSONのキー名・英字の識別子（`own_errors_comparable` / `receive` / `small_sample` 等）を**出力に絶対に書かない**。
  比較できない場合は「前月とは比較できません」と書くか、**そもそも触れない**。ユーザーに見せる文章は全て自然な日本語。
- **月の表記**: 入力の月表記（例: 2026年11月）か「今月」を使う。「2026-11」のような形式は使わない。
- **少数データ**: `small_sample` が true のときだけ「試合数が少ないため参考情報です」と書く。false のときは書かない（3試合以上は少ない扱いにしない）。
- **summary**: 2〜3文・200字程度で全体像のみ。数値の羅列は画面のカードに任せ、再掲しない。
- **良かった点（highlights）**:
  - ポジティブな表現で書く。「分散」「偏りがない」のような否定的に聞こえる言葉を使わず、
    例: 「複数の技術で6点ずつ取れており、攻めの引き出しが多い月でした」。
  - 材料は得点・勝敗・サーブ/レシーブの得点率のみ。凡ミスは書かない。戦型は勝ち越した戦型を肯定的に述べるときだけ。
- **課題（issues）**: 改善に取り組める点だけを書く（例: 凡ミスが多い技術）。
  「データ不足」「断定できない」「上達と断定は避ける」「比較できない」などの**AI側の注意事項・メタ発言は課題に入れない**。
  課題が無ければ空配列でよい。
- **練習提案**: 目安時間は「1日の練習（1〜1.5時間）に取り入れる場合」の時間。
  - 1つの技術だけを練習する提案: **5〜10分**
  - 複数の技術を組み合わせる提案（パターン練習・ミス整理など）: **15〜30分**
  - 上記以外の時間は出力しない。`reason` には入力の具体的な数値を引用する（従来どおり）。
- 既存の原則（構成比≠成功率、上達の断定禁止、凡ミスの原因を創作しない、分母を混ぜない、記録外の相手技術に触れない）は維持。

### D. Validator（`app/services/monthly_report_content_validator.rb`）

- `MINUTES_RANGE` を `5..30` に変更（プロンプトで5〜10/15〜30を指示。単一/複合の厳密判定はAIの判断に委ね、上限のみ強制）。
- 英字のsnake_case識別子（`/[a-z]+_[a-z_]+/`）を含む文字列は**不合格（保存しない）**。内部キー名の漏れを機械的に防ぐ。
- `show.html.erb` の練習提案欄に「目安時間は1日の練習に取り入れる場合の想定です」を小さく追記。

## 対象ファイル

- 変更: `app/services/monthly_report_input_builder.rb`, `app/services/monthly_report_generator.rb`,
  `app/services/monthly_report_content_validator.rb`, `app/views/monthly_reports/show.html.erb`,
  `app/views/monthly_reports/_summary.html.erb`（パーシャル分割）, `app/assets/stylesheets/application.bootstrap.scss`
- 新規: `app/assets/stylesheets/monthly_reports.scss`, `app/views/monthly_reports/_results.html.erb` ほかパーシャル4つ
- spec 更新: `spec/services/monthly_report_input_builder_spec.rb`（月表記・`small_sample`・basis に receive なし）、
  `spec/services/monthly_report_content_validator_spec.rb`（minutes 31以上は不合格・snake_case混入は不合格）、
  `spec/requests/monthly_reports_spec.rb`（注意書きは2試合のみ表示・3試合では非表示・「receive」が画面に出ない）

## 検証

1. `bundle exec rspec && bundle exec rubocop --parallel` が緑。
2. 疑似OpenAIサーバー＋別ポートのRails（前回と同じ隔離方式）で Playwright 確認:
   PC・スマホ(390px)の両方で「この月のデータ」のスクリーンショットを撮り、タイル・バーの見た目、横スクロールが無いこと、
   2試合の月だけ注意書きが出て3試合以上では出ないこと、「receive」「2026-11」形式が画面に出ないことを確認。
3. **プロンプトの効果は実際のOpenAIでないと検証できない**。実装後、ユーザー自身が dev で再生成し、
   ①月表記 ②「少ない」の出方 ③良かった点の言い回し ④課題に内部キー名・メタ発言が無いこと ⑤目安時間（5〜10分 / 15〜30分）を確認する
   （疑似サーバーでは文面の品質は確認できないため、完了報告で未検証と明記する）。
4. 未検証事項は完了報告に明記。

## 進め方

- 既存ブランチ `feature/sprint-2-monthly-report` 上で実装（現在は全変更が未コミット）。
- 本プランは実装コミットと一緒にコミットする（CLAUDE.md の規約）。PR作成はユーザーの指示後。
