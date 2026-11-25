require 'rails_helper'

RSpec.describe MonthlyReportContentValidator do
  let(:valid) do
    {
      "summary" => "今月は3試合でした。", "highlights" => ["フォアドライブの得点が多かった"], "issues" => [],
      "practice_menu" => [{ "title" => "ツッツキ練習", "reason" => "構成比が20%でした", "minutes" => 15 }]
    }
  end

  it "正常なデータは整形して返す" do
    expect(described_class.validate(valid.merge("extra" => "x"))).to eq valid
  end

  it "Hash以外はnil" do
    expect(described_class.validate(nil)).to be_nil
    expect(described_class.validate([])).to be_nil
  end

  it "必須キー欠落はnil" do
    expect(described_class.validate(valid.except("summary"))).to be_nil
    expect(described_class.validate(valid.except("practice_menu"))).to be_nil
  end

  it "練習提案が0件・4件はnil" do
    expect(described_class.validate(valid.merge("practice_menu" => []))).to be_nil
    four = Array.new(4) { valid["practice_menu"].first }
    expect(described_class.validate(valid.merge("practice_menu" => four))).to be_nil
  end

  it "highlightsが上限超過ならnil" do
    expect(described_class.validate(valid.merge("highlights" => Array.new(5, "a")))).to be_nil
  end

  it "reasonが空・minutesが不正・文字列ならnil" do
    menu = valid["practice_menu"].first
    [menu.merge("reason" => " "), menu.merge("minutes" => 0), menu.merge("minutes" => "15"),
     menu.merge("minutes" => 15.5), menu.merge("title" => "あ" * 41)].each do |bad|
      expect(described_class.validate(valid.merge("practice_menu" => [bad]))).to be_nil
    end
  end

  it "summaryが長すぎるとnil" do
    expect(described_class.validate(valid.merge("summary" => "あ" * 401))).to be_nil
  end
end
