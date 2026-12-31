require "digest"

# 月間レポートの入力集計。ここで作るHashが「AIプロンプトの根拠」「画面の数値」「fingerprintの元」を兼ねる。
# 選手名・相手名・メモ・メールなどの個人情報は一切含めない。
class MonthlyReportInputBuilder
  MIN_ELIGIBLE_MATCHES = 2
  # 凡ミスを記録できるようになった日時（入力UIの本番デプロイ v145 = 2026-11-14 01:02 JST）。
  # これより前に作成された試合の凡ミス0は「ミスなし」ではなく「未記録」なので集計・比較から除外する。
  OWN_ERROR_TRACKING_START = Time.zone.parse("2026-11-14 01:02:00 +0900")
  TOP_LIMIT = 3
  # サーブ・レシーブのパターン（回転・サーブ・レシーブ）を集計対象にする最小使用回数
  MIN_PATTERN_USES = 3
  # 分析可能な試合がこの数以下の月は「少数データ」。判定はAIに任せずコード側で確定させる。
  SMALL_SAMPLE_MAX = 2

  attr_reader :month

  def initialize(user:, month:)
    @user = user
    @month = month.beginning_of_month
  end

  def input
    @input ||= { current: current_summary, previous_month: previous_comparison }
  end

  def fingerprint
    @fingerprint ||= Digest::SHA256.hexdigest(input.to_json)
  end

  def completed_match_count
    current_matches.size
  end

  # 分析可能データ（technique=scoresあり / serve_receive=patternsあり）を持つ試合数
  def eligible_match_count
    @eligible_match_count ||= analyzable(current_matches).size
  end

  def eligible?
    eligible_match_count >= MIN_ELIGIBLE_MATCHES
  end

  def in_progress?
    @month == Date.current.beginning_of_month
  end

  private

  def current_summary
    summary = summarize(current_matches, @month)
    summary.merge(small_sample: summary[:analyzable_match_count] <= SMALL_SAMPLE_MAX)
  end

  def current_matches
    @current_matches ||= match_infos_for(@month)
  end

  def match_infos_for(month)
    @user.match_infos.completed.where(match_date: month.all_month)
      .includes(:games, :scores, :serve_receive_patterns).order(:id).to_a
  end

  def analyzable(matches)
    matches.select { |m| m.serve_receive? ? m.serve_receive_patterns.any? : m.scores.any? }
  end

  def summarize(matches, month)
    {
      month: month.strftime("%Y年%-m月"),
      in_progress: month == Date.current.beginning_of_month,
      completed_match_count: matches.size,
      analyzable_match_count: analyzable(matches).size,
      results: results(matches),
      technique_shares: technique_shares(matches),
      own_errors: own_errors(matches),
      opponent_playstyles: opponent_playstyles(matches),
      serve_receive: serve_receive(matches)
    }
  end

  def results(matches)
    results = matches.map(&:result)
    { win: results.count(:win), lose: results.count(:lose), unknown: results.count(&:nil?) }
  end

  def technique_matches(matches)
    matches.select { |m| m.technique? && m.scores.any? }
  end

  # 「自分の全得点に占める割合」（計算上は receive を除外）。成功率ではない。
  def technique_shares(matches)
    targets = technique_matches(matches)
    entries = Score.allowed_batting_styles.filter_map { |style| share_entry(targets, style) }
    return nil if entries.empty?

    { match_count: targets.size, basis: "自分の全得点に占める割合",
      items: entries.sort_by { |e| [-e[:share], e[:technique]] }.first(5) }
  end

  def share_entry(targets, style)
    entry = GrowthDashboardAggregator.new(match_infos: targets, batting_style: style).monthly_usage_share_series.first
    return nil if entry.nil? || entry[:score].zero?

    { technique: Score.human_enum_name(:batting_style, style), share: entry[:share],
      score: entry[:score], total_score: entry[:total_score] }
  end

  def own_errors(matches)
    targets = technique_matches(matches)
    recorded = targets.select { |m| m.created_at >= OWN_ERROR_TRACKING_START }
    return nil if recorded.empty?

    scores = recorded.flat_map(&:scores).reject { |s| s.batting_style.to_s == "receive" }
    { match_count: recorded.size, excluded_unrecorded_match_count: targets.size - recorded.size,
      total: scores.sum(&:own_error_count), top: top_own_errors(scores) }
  end

  def top_own_errors(scores)
    scores.group_by { |s| s.batting_style.to_s }
      .map { |style, list| own_error_entry(style, list) }
      .select { |e| e[:count].positive? }.sort_by { |e| [-e[:count], e[:technique]] }.first(TOP_LIMIT)
  end

  def own_error_entry(style, list)
    { technique: Score.human_enum_name(:batting_style, style), count: list.sum(&:own_error_count) }
  end

  def opponent_playstyles(matches)
    entries = OpponentTypeWinRateAggregator.new(match_infos: matches, attribute: :opponent_playstyle).type_win_rates
    { unset_match_count: matches.count { |m| m.opponent_playstyle.nil? },
      items: entries.sort_by { |e| e[:type_label] },
      losing_labels: entries.select { |e| e[:lose_count] > e[:win_count] }.pluck(:type_label).sort }
  end

  def serve_receive(matches)
    targets = matches.select { |m| m.serve_receive? && m.serve_receive_patterns.any? }
    return nil if targets.empty?

    patterns = targets.flat_map(&:serve_receive_patterns)
    { match_count: targets.size, point_count: patterns.size }.merge(serve_receive_stats(patterns))
  end

  def serve_receive_stats(patterns)
    analyzer = ServeReceiveAnalyzer.new(patterns: patterns)
    {
      serve_length: slim(analyzer.serve_length_stats),
      serve_spins: ranked(analyzer.serve_spin_stats),
      serve_patterns: ranked(analyzer.serve_pattern_stats),
      receive_patterns: ranked(analyzer.receive_pattern_stats)
    }.compact
  end

  # 使用回数が MIN_PATTERN_USES 未満は偶然の影響が大きいので除外。得点率50%以上は得点側、未満は失点側に振り分ける。
  # 該当が1件も無ければ nil（入力・画面に載せない）
  def ranked(stats)
    usable = stats.select { |s| s[:uses] >= MIN_PATTERN_USES }
    high, low = usable.partition { |s| s[:rate] >= 50 }
    result = { high_score_rate: top_by(high) { |s| -s[:rate] }, high_lost_rate: top_by(low) { |s| s[:rate] } }
    result.values.all?(&:empty?) ? nil : result
  end

  def top_by(entries)
    slim(entries.sort_by { |s| [yield(s), -s[:uses], s[:label]] }.first(TOP_LIMIT))
  end

  def slim(stats)
    stats.map { |s| s.slice(:label, :score, :lost_score, :rate, :lost_rate, :uses) }
  end

  # 前月に完了試合が無ければ「比較なし」(nil)。凡ミスは両月とも記録導入後のデータのみのとき比較可能。
  def previous_comparison
    previous = @month.prev_month
    matches = match_infos_for(previous)
    return nil if matches.empty?

    summarize(matches, previous).merge(own_errors_comparable: own_errors_comparable?(matches))
  end

  def own_errors_comparable?(previous_matches)
    (technique_matches(current_matches) + technique_matches(previous_matches)).all? do |m|
      m.created_at >= OWN_ERROR_TRACKING_START
    end
  end
end
