# 月間レポートの生成。
# - 生成条件・再生成間隔・日次上限・同時生成を確認してから OpenaiClient を呼ぶ
# - fingerprint は AI 呼び出し「前」に計算した値を保存する（生成中のデータ変更を「更新あり」にするため）
# - 成功時のみ content を更新。失敗時は既存の有効な content を壊さず last_failed_at のみ更新
class MonthlyReportGenerator
  CLAIM_TTL = 45.seconds
  MIN_INTERVAL = 60.seconds
  DAILY_LIMIT = 5

  SYSTEM_PROMPT = <<~PROMPT.freeze
    あなたは卓球の月間振り返りレポートを作るコーチです。ユーザーが渡すJSON集計値だけを根拠に、日本語でJSONを返してください。
    出力形式: {"summary": 文字列, "highlights": [文字列...最大4件], "issues": [文字列...最大4件],
    "practice_menu": [{"title": 短い練習名, "reason": 根拠, "minutes": 整数}...1〜3件]}
    用語・表記:
    - JSONのキー名や英字の識別子(own_errors_comparable, receive, small_sample など)は出力に絶対に書かない。ユーザーに見せる文章はすべて自然な日本語にする
    - 月は入力の月表記(例: 2026年11月)か「今月」「前月」と書く。「2026-11」のような形式は使わない
    - 前月と凡ミスを比較できない場合は、「前月とは比較できません」と書くか、そもそも触れない
    - small_sample が true のときだけ「試合数が少ないため参考情報です」と書く。false のときは試合数が少ないとは書かない
    各項目の書き方:
    - summary: 2〜3文・200字程度で全体像だけを書く。数値の羅列は画面のカードに任せ、再掲しない
    - highlights(良かった点): ポジティブな表現で書く。「分散」「偏りがない」など否定的に聞こえる言葉は使わず、
      例: 「複数の技術で6点ずつ取れており、攻めの引き出しが多い月でした」のように書く。
      材料は得点・勝敗・戦型別の勝敗。凡ミスは書かない。
      勝ち越した戦型(opponent_playstyles)があれば1件まで、試合数を添えて肯定的に書く。試合数が少ない戦型は断定しない
      データがあれば3〜4件を目安にし、データが無い項目を無理に埋めない
      凡ミスの回数が多い上位に入っている技術は、できるだけ良かった点に使わず、凡ミスの少ない(上位に入っていない)技術を優先する
    - issues(課題): 改善に取り組める点だけを書く(例: 凡ミスが多い技術)。「データ不足」「断定できない」「上達と断定は避ける」
      「比較できない」などAI側の注意事項は課題に入れない。課題が無ければ空配列にする
      凡ミスの多い技術から2〜3件を目安にする。課題に書いてよい戦型は opponent_playstyles.losing_labels に含まれるものだけで、1件まで、試合数を添えて書く。
      losing_labels が空なら戦型は課題に書かない(勝ち越し・同数の戦型を課題に書いてはいけない)
      得点源でもある技術の凡ミスを課題に書くときは、「得点源でもあるので、ミスを減らせればさらに伸ばせます」のように、
      その技術について1つの項目として前向きにまとめる(同じ技術を良かった点と課題で別々に評価しない)
    - practice_menu: minutes は1日の練習(1〜1.5時間)に取り入れる場合の目安時間。
      1つの技術だけを練習する提案は5〜10分、複数の技術を組み合わせる提案(パターン練習・ミス整理など)は15〜30分。それ以外の時間は出力しない。
      reason には入力JSONの具体的な数値を必ず引用する。実施記録ではなく提案であることを前提にする
      reason は「数値 → そこから言える課題 → だから提案する練習」の順で、1つの技術(または1つの観点)に絞って書く。
      異なる技術や性質の違う数値(凡ミスの回数と得点数など)を「も」「でも」「さらに」でつないで並べない。
      悪い例: 「バックツッツキで4本の凡ミスがあり、フォアツッツキでも8点取れていました。」
      良い例: 「バックツッツキの凡ミスが4本と最も多かったため、台上でバックツッツキを安定させる練習を提案します。」
    文章の自然さ:
    - 「も」「でも」「さらに」などの接続は、前後の内容が実際に並列・対比になるときだけ使う。書く前に、数値を引用しても自然な日本語になっているか確認する
    - 技術の得点構成比と凡ミスは対象試合数が異なることがある。得点数と凡ミス回数を同じ文で比較したり、割合・比率を計算したりしない
    厳守事項:
    - 技術の「得点構成比」は成功率・使用頻度ではない。構成比が増えただけで「上達した」と断定しない
    - 得点・相手の好プレー・自分の凡ミスを区別する。凡ミスの原因や、集計値に無い相手の技術・ネット/エッジ等には言及しない
    - 技術分析とサーブ・レシーブ分析は分母が異なるので混ぜない。数値には対象試合数・ポイント数を添える
    - 勝敗不明・戦型未設定・前月なし・凡ミスの記録なしの項目は、断定せず触れないか簡潔に触れるにとどめる
  PROMPT

  # サーブ・レシーブのデータがある月だけ SYSTEM_PROMPT の後ろに追加する（技術のみの月のプロンプトは変えない）
  SERVE_RECEIVE_PROMPT = <<~PROMPT.freeze

    サーブ・レシーブ分析がある月の追加ルール(以下は上記の指示より優先する):
    - 出力に "serve_receive": {"highlights": [文字列...最大2件], "issues": [文字列...最大2件]} を必ず追加する。
      書く内容が無い場合も省略せず、highlights / issues を空配列にする
    - 技術別の highlights / issues の根拠にしてよいのは、入力の results / technique_shares / own_errors / opponent_playstyles だけ。
      serve_receive の中(serve_length / serve_spins / serve_patterns / receive_patterns)の値は、技術別の highlights / issues には1文字も使わない。
      サーブの長さ(ショート・ハーフロング・ロング)・回転・3球目、レシーブの技術・4球目、レシーブミス、レシーブエースの話は serve_receive の中にだけ書く。
      悪い例(技術別の課題に書いてはいけない): 「ロングのサーブは失点が6点と多かったです。」「チキータからのレシーブミスが2本ありました。」
      technique_shares / own_errors にある技術名の「サーブ」「サーブミス」は、技術別に書いてよい。
      技術分析のデータが無い月は、技術別の highlights / issues は空配列にする
    - serve_receive の入力は、使用回数3回以上のものだけが入っている。パターン・回転は high_score_rate(得点率が高い)と
      high_lost_rate(失点率が高い)に分かれている。使用回数(uses)が少ないものは断定せず、使用回数を添える
    - 良かった点は high_score_rate からだけ、課題は high_lost_rate からだけ書く(逆にしない)。サーブの長さ別(serve_length)も使ってよい
    - 「レシーブミス」は自分のレシーブミスによる失点、「レシーブエース」はレシーブからの得点。レシーブミスを良かった点に書かない
    - 回転は組み合わせ単位(例: 逆横下回転ナックル)で集計されている。入力のラベルをそのまま使い、回転の組み合わせを分解して言い換えない
    - 回転の質・回転量・コース・相手の対応など、集計値に無い原因は書かない
    - practice_menu は1〜5件(技術由来は最大3件、サーブ・レシーブ由来は最大2件)。各項目に "category" を付ける
      ("technique" または "serve_receive")。目安時間(minutes)の合計は60分以内にする
    - サーブ・レシーブ由来の reason はサーブ・レシーブの数値だけを引用し、技術分析の数値と混ぜない
  PROMPT
  SERVE_RECEIVE_MAX_TOKENS = 2000

  def self.call(user:, month:)
    new(user: user, month: month).call
  end

  def initialize(user:, month:)
    @user = user
    @builder = MonthlyReportInputBuilder.new(user: user, month: month)
  end

  # => :generated / :failed / :busy / :too_soon / :daily_limit / :ineligible / :future / :not_needed
  def call
    return :future if @builder.month > Date.current.beginning_of_month
    return :ineligible unless @builder.eligible?

    @report = MonthlyReport.create_or_find_by!(user: @user, month: @builder.month)
    fingerprint = @builder.fingerprint # AI呼び出し前に確定
    return :not_needed if @report.state_for(fingerprint) == :fresh
    return :daily_limit if daily_limit_reached?
    return unclaimed_reason unless claim

    begin
      generate(fingerprint)
    ensure
      @report.update_columns(generating_at: nil) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  private

  def daily_limit_reached?
    today_logs = AiUsageLog.where(user_id: @user.id, feature: "monthly_report", created_at: Time.zone.now.all_day)
    today_logs.count >= DAILY_LIMIT
  end

  def claim
    now = Time.current
    MonthlyReport.where(id: @report.id)
      .where("generating_at IS NULL OR generating_at < ?", now - CLAIM_TTL)
      .where("last_attempt_at IS NULL OR last_attempt_at < ?", now - MIN_INTERVAL)
      .update_all(generating_at: now, last_attempt_at: now).positive? # rubocop:disable Rails/SkipsModelValidations
  end

  def unclaimed_reason
    @report.reload
    @report.generating_at.present? && @report.generating_at > Time.current - CLAIM_TTL ? :busy : :too_soon
  end

  def generate(fingerprint)
    content = request_content
    return save_failure unless content

    @report.update_columns( # rubocop:disable Rails/SkipsModelValidations
      content: content, input_fingerprint: fingerprint, match_count: @builder.eligible_match_count,
      generated_at: Time.current, last_failed_at: nil
    )
    :generated
  end

  def serve_receive_included?
    @builder.input[:current][:serve_receive].present?
  end

  def system_prompt
    serve_receive_included? ? SYSTEM_PROMPT + SERVE_RECEIVE_PROMPT : SYSTEM_PROMPT
  end

  def request_content
    result = OpenaiClient.chat(
      feature: "monthly_report", system: system_prompt, user_prompt: "集計値:\n#{@builder.input.to_json}",
      json: true, max_completion_tokens: serve_receive_included? ? SERVE_RECEIVE_MAX_TOKENS : 1500,
      timeout: 20, user: @user
    )
    return nil unless result&.success?

    MonthlyReportContentValidator.validate(JSON.parse(result.content), serve_receive_month: serve_receive_included?)
  rescue StandardError => e
    Rails.logger.error("MonthlyReportGenerator error: #{e.class}")
    nil
  end

  def save_failure
    @report.update_columns(last_failed_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
    :failed
  end
end
