# AIが返した月間レポートJSONの検証。不合格は nil（保存しない）、合格なら既知キーのみに整形して返す。
class MonthlyReportContentValidator
  SUMMARY_MAX = 400
  LIST_MAX = 4
  LIST_ITEM_MAX = 200
  MENU_RANGE = (1..3)
  # サーブ・レシーブのセクションを含む出力のみ、練習提案を最大5件・合計60分以内まで許可する
  SERVE_RECEIVE_MENU_RANGE = (1..5)
  SERVE_RECEIVE_LIST_MAX = 2
  SERVE_RECEIVE_TOTAL_MINUTES_MAX = 60
  CATEGORIES = %w[technique serve_receive].freeze
  TITLE_MAX = 40
  REASON_MAX = 300
  MINUTES_RANGE = (5..30)
  # AIが入力JSONの内部キー名（own_errors_comparable 等）をそのまま出力するのを防ぐ
  INTERNAL_KEY_PATTERN = /[a-z]+_[a-z_]+/

  # サーブ・レシーブ分析に固有の表現。サーブ・レシーブのある月の技術別項目から除外する。
  # 「サーブ」単体・「サーブミス」は技術分析の技術名なので含めない。「ポイント」は数字直後のみ（「改善のポイント」は残す）
  SERVE_RECEIVE_ONLY_PATTERN = /レシーブ|ショートサーブ|ロングサーブ|ハーフロング|逆横|順横|\d+ポイント/

  def self.validate(data, serve_receive_month: false)
    new(data, serve_receive_month: serve_receive_month).validate
  end

  def initialize(data, serve_receive_month: false)
    @data = data
    @serve_receive_month = serve_receive_month
  end

  def validate
    return nil unless @data.is_a?(Hash)

    serve_receive = serve_receive_section
    return nil if @data.key?("serve_receive") && serve_receive.nil?

    finalize(build_result(serve_receive))
  end

  private

  def finalize(result)
    return nil unless result

    result = strip_serve_receive_from_technique(result) if @serve_receive_month
    internal_key_leaked?(result) ? nil : result
  end

  # 技術別の良かった点・課題・技術由来の練習提案に混入したサーブ・レシーブ固有の内容を除く
  def strip_serve_receive_from_technique(result)
    menu = result["practice_menu"].reject { |item| technique_item?(item) && serve_receive_only?(item) }
    result.merge(
      "highlights" => result["highlights"].grep_v(SERVE_RECEIVE_ONLY_PATTERN),
      "issues" => result["issues"].grep_v(SERVE_RECEIVE_ONLY_PATTERN),
      "practice_menu" => menu.presence || result["practice_menu"]
    )
  end

  def technique_item?(item)
    item["category"] != "serve_receive"
  end

  def serve_receive_only?(item)
    [item["title"], item["reason"]].any? { |text| text.match?(SERVE_RECEIVE_ONLY_PATTERN) }
  end

  def build_result(serve_receive)
    summary = @data["summary"]
    highlights = string_list(@data["highlights"])
    issues = string_list(@data["issues"])
    menu = practice_menu(@data["practice_menu"], serve_receive)
    return nil unless valid_string?(summary, SUMMARY_MAX) && highlights && issues && menu

    result = { "summary" => summary.strip, "highlights" => highlights, "issues" => issues, "practice_menu" => menu }
    result["serve_receive"] = serve_receive if serve_receive
    result
  end

  def internal_key_leaked?(result)
    texts = [result["summary"], *result["highlights"], *result["issues"]]
    texts += result["serve_receive"].values.flatten if result["serve_receive"]
    texts += result["practice_menu"].flat_map { |item| [item["title"], item["reason"]] }
    texts.any? { |text| text.match?(INTERNAL_KEY_PATTERN) }
  end

  def valid_string?(value, max)
    value.is_a?(String) && value.strip.present? && value.strip.length <= max
  end

  # 任意キー。キーが無ければ nil（旧形式・技術のみの月）。不正なら nil を返し、呼び出し側で不合格にする
  def serve_receive_section
    section = @data["serve_receive"]
    return nil unless section.is_a?(Hash)

    highlights = string_list(section["highlights"], SERVE_RECEIVE_LIST_MAX)
    issues = string_list(section["issues"], SERVE_RECEIVE_LIST_MAX)
    highlights && issues ? { "highlights" => highlights, "issues" => issues } : nil
  end

  def string_list(list, max = LIST_MAX)
    return nil unless list.is_a?(Array) && list.size <= max
    return nil unless list.all? { |item| valid_string?(item, LIST_ITEM_MAX) }

    list.map(&:strip)
  end

  def practice_menu(list, serve_receive)
    return nil unless list.is_a?(Array) && menu_range(serve_receive).cover?(list.size)

    items = list.map { |item| menu_item(item, allow_category: serve_receive.present?) }
    return nil unless items.all?
    return nil if serve_receive && total_minutes_exceeded?(items)

    items
  end

  def menu_range(serve_receive)
    serve_receive ? SERVE_RECEIVE_MENU_RANGE : MENU_RANGE
  end

  def total_minutes_exceeded?(items)
    items.sum { |item| item["minutes"] } > SERVE_RECEIVE_TOTAL_MINUTES_MAX
  end

  def menu_item(item, allow_category:)
    return nil unless item.is_a?(Hash) && valid_menu_fields?(item)
    return nil unless valid_category?(item, allow_category)

    result = { "title" => item["title"].strip, "reason" => item["reason"].strip, "minutes" => item["minutes"] }
    result["category"] = item["category"] if item["category"]
    result
  end

  def valid_menu_fields?(item)
    valid_string?(item["title"], TITLE_MAX) && valid_string?(item["reason"], REASON_MAX) &&
      item["minutes"].is_a?(Integer) && MINUTES_RANGE.cover?(item["minutes"])
  end

  # category は任意。サーブ・レシーブのある月だけ許可し、許可値以外は不合格
  def valid_category?(item, allow_category)
    return true unless item.key?("category")

    allow_category && CATEGORIES.include?(item["category"])
  end
end
