# AIが返した月間レポートJSONの検証。不合格は nil（保存しない）、合格なら既知キーのみに整形して返す。
class MonthlyReportContentValidator
  SUMMARY_MAX = 400
  LIST_MAX = 4
  LIST_ITEM_MAX = 200
  MENU_RANGE = (1..3)
  TITLE_MAX = 40
  REASON_MAX = 300
  MINUTES_RANGE = (5..30)
  # AIが入力JSONの内部キー名（own_errors_comparable 等）をそのまま出力するのを防ぐ
  INTERNAL_KEY_PATTERN = /[a-z]+_[a-z_]+/

  def self.validate(data)
    new(data).validate
  end

  def initialize(data)
    @data = data
  end

  def validate
    return nil unless @data.is_a?(Hash)

    summary = @data["summary"]
    highlights = string_list(@data["highlights"])
    issues = string_list(@data["issues"])
    menu = practice_menu(@data["practice_menu"])
    return nil unless valid_string?(summary, SUMMARY_MAX) && highlights && issues && menu

    result = { "summary" => summary.strip, "highlights" => highlights, "issues" => issues, "practice_menu" => menu }
    internal_key_leaked?(result) ? nil : result
  end

  private

  def internal_key_leaked?(result)
    texts = [result["summary"], *result["highlights"], *result["issues"]]
    texts += result["practice_menu"].flat_map { |item| [item["title"], item["reason"]] }
    texts.any? { |text| text.match?(INTERNAL_KEY_PATTERN) }
  end

  def valid_string?(value, max)
    value.is_a?(String) && value.strip.present? && value.strip.length <= max
  end

  def string_list(list)
    return nil unless list.is_a?(Array) && list.size <= LIST_MAX
    return nil unless list.all? { |item| valid_string?(item, LIST_ITEM_MAX) }

    list.map(&:strip)
  end

  def practice_menu(list)
    return nil unless list.is_a?(Array) && MENU_RANGE.cover?(list.size)

    items = list.map { |item| menu_item(item) }
    items.all? ? items : nil
  end

  def menu_item(item)
    return nil unless item.is_a?(Hash)
    return nil unless valid_string?(item["title"], TITLE_MAX) && valid_string?(item["reason"], REASON_MAX)
    return nil unless item["minutes"].is_a?(Integer) && MINUTES_RANGE.cover?(item["minutes"])

    { "title" => item["title"].strip, "reason" => item["reason"].strip, "minutes" => item["minutes"] }
  end
end
