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
    "practice_menu": [{"title": 短い練習名, "reason": 根拠, "minutes": 5〜120の整数}...1〜3件]}
    厳守事項:
    - 技術の「得点構成比」は成功率・使用頻度ではない。構成比が増えただけで「上達した」と断定しない
    - 得点・相手の好プレー・自分の凡ミスを区別する。凡ミスの原因や、集計値に無い相手の技術・ネット/エッジ等には言及しない
    - 技術分析とサーブ・レシーブ分析は分母が異なるので混ぜない。数値には対象試合数・ポイント数を添える
    - 勝敗不明・戦型未設定・前月なし(previous_monthがnull)・own_errorsがnull・データ不足の項目は断定せず、触れる場合は「データ不足」と書く
    - own_errors_comparable が true でない限り、前月との凡ミス比較はしない
    - practice_menu の reason には、入力JSONの具体的な数値を必ず引用する。実施記録ではなく提案であることを前提にする
    - 試合数が少ない月は、傾向を断定せず参考情報として書く
  PROMPT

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

  def request_content
    result = OpenaiClient.chat(
      feature: "monthly_report", system: SYSTEM_PROMPT, user_prompt: "集計値:\n#{@builder.input.to_json}",
      json: true, max_completion_tokens: 1500, timeout: 20, user: @user
    )
    return nil unless result&.success?

    MonthlyReportContentValidator.validate(JSON.parse(result.content))
  rescue StandardError => e
    Rails.logger.error("MonthlyReportGenerator error: #{e.class}")
    nil
  end

  def save_failure
    @report.update_columns(last_failed_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
    :failed
  end
end
