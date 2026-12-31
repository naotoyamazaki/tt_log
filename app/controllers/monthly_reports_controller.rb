class MonthlyReportsController < ApplicationController
  before_action :require_login
  before_action :set_month, only: %i[show create]

  MONTH_FORMAT = /\A\d{4}-(0[1-9]|1[0-2])\z/
  INVALID_MONTH_MESSAGE = "月の指定が正しくありません。".freeze

  CREATE_MESSAGES = {
    generated: [:notice, "月間レポートを生成しました。"],
    failed: [:alert, "レポートの生成に失敗しました。時間をおいてもう一度お試しください。"],
    busy: [:alert, "生成中です。しばらくしてから再読み込みしてください。"],
    too_soon: [:alert, "続けて生成することはできません。1分ほど待ってからお試しください。"],
    daily_limit: [:alert, "本日の生成回数の上限に達しました。明日またお試しください。"],
    ineligible: [:alert, "分析できる試合が2試合以上ある月のみ生成できます。"],
    future: [:alert, "未来の月のレポートは作成できません。"],
    not_needed: [:notice, "対象データに変更がないため、保存済みのレポートを表示します。"]
  }.freeze

  def index
    counts = current_user.match_infos.completed.group(:match_date).count
    @month_counts = counts.each_with_object(Hash.new(0)) { |(date, n), h| h[date.beginning_of_month] += n }
    @reports = current_user.monthly_reports.index_by(&:month)
    @states = @reports.transform_values { |report| report_state(report) }
  end

  def show
    @builder = MonthlyReportInputBuilder.new(user: current_user, month: @month)
    @report = current_user.monthly_reports.find_by(month: @month)
    @state = @report ? @report.state_for(@builder.fingerprint) : :not_generated
    @can_generate = @builder.eligible? && @state != :fresh
  end

  def create
    result = MonthlyReportGenerator.call(user: current_user, month: @month)
    type, message = CREATE_MESSAGES.fetch(result)
    redirect_to monthly_report_path(@month.strftime("%Y-%m")), type => message
  end

  private

  def report_state(report)
    builder = MonthlyReportInputBuilder.new(user: current_user, month: report.month)
    report.state_for(builder.fingerprint)
  end

  def set_month
    raw = params[:month].to_s
    return redirect_to(monthly_reports_path, alert: INVALID_MONTH_MESSAGE) unless MONTH_FORMAT.match?(raw)

    @month = Date.strptime(raw, "%Y-%m")
    redirect_to monthly_reports_path, alert: CREATE_MESSAGES[:future].last if @month > Date.current.beginning_of_month
  end
end
