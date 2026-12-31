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

  it "練習提案が0件はnil、4件は先頭3件に切り詰める" do
    expect(described_class.validate(valid.merge("practice_menu" => []))).to be_nil
    four = Array.new(4) { |i| valid["practice_menu"].first.merge("title" => "練習#{i}") }
    result = described_class.validate(valid.merge("practice_menu" => four))
    expect(result["practice_menu"].map { |m| m["title"] }).to eq %w[練習0 練習1 練習2]
  end

  it "highlightsが上限超過なら先頭4件に切り詰める（不合格にしない）" do
    result = described_class.validate(valid.merge("highlights" => %w[a b c d e]))
    expect(result["highlights"]).to eq %w[a b c d]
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

  it "minutesは5〜30のみ許可し、31以上・4以下はnil" do
    menu = valid["practice_menu"].first
    [5, 10, 30].each do |ok|
      expect(described_class.validate(valid.merge("practice_menu" => [menu.merge("minutes" => ok)]))).not_to be_nil
    end
    [4, 31, 60, 120].each do |bad|
      expect(described_class.validate(valid.merge("practice_menu" => [menu.merge("minutes" => bad)]))).to be_nil
    end
  end

  describe "serve_receive セクション" do
    let(:sr) { { "highlights" => ["ショートサーブの得点率が高い"], "issues" => ["ナックルの失点が多い"] } }
    let(:menu_item) { { "title" => "練習", "reason" => "根拠", "minutes" => 10, "category" => "serve_receive" } }

    it "あれば整形して返し、旧形式(キー無し)も合格" do
      expect(described_class.validate(valid.merge("serve_receive" => sr))["serve_receive"]).to eq sr
      expect(described_class.validate(valid)).not_to have_key("serve_receive")
    end

    it "件数超過は先頭2件に切り詰め、型不正・内部キー混入はnil" do
      truncated = described_class.validate(valid.merge("serve_receive" => sr.merge("issues" => %w[a b c d])))
      expect(truncated["serve_receive"]["issues"]).to eq %w[a b]
      expect(described_class.validate(valid.merge("serve_receive" => "文字列"))).to be_nil
      leaked = sr.merge("issues" => ["serve_weak_patterns が多い"])
      expect(described_class.validate(valid.merge("serve_receive" => leaked))).to be_nil
    end

    it "practice_menuは5件まで合格、6件は先頭5件に切り詰める" do
      menu = Array.new(5) { menu_item.merge("minutes" => 10) }
      expect(described_class.validate(valid.merge("serve_receive" => sr, "practice_menu" => menu))).not_to be_nil
      result = described_class.validate(valid.merge("serve_receive" => sr, "practice_menu" => menu + [menu_item]))
      expect(result["practice_menu"].size).to eq 5
    end

    context "サーブ・レシーブのある月で AI が serve_receive セクションを省略した場合" do
      def month_menu(count: 3, minutes: 10, category: "technique")
        Array.new(count) { menu_item.merge("minutes" => minutes, "category" => category) }
      end

      def run_month(menu)
        described_class.validate(valid.merge("practice_menu" => menu), serve_receive_month: true)
      end

      it "category付き・最大5件でも合格し、serve_receive キーは出力に含まれない" do
        result = run_month(month_menu(count: 5))
        expect(result["practice_menu"].size).to eq 5
        expect(result).not_to have_key("serve_receive")
      end

      it "6件は5件に、合計60分超は末尾を落として収め、不正categoryは不合格" do
        expect(run_month(month_menu(count: 6))["practice_menu"].size).to eq 5
        expect(run_month(month_menu(count: 3, minutes: 21))["practice_menu"].size).to eq 2
        expect(run_month(month_menu(count: 1, category: "other"))).to be_nil
      end
    end

    it "技術のみ(serve_receive無し)は4件を3件に切り詰め、categoryは不可(回帰)" do
      menu = valid["practice_menu"].first
      expect(described_class.validate(valid.merge("practice_menu" => Array.new(4) { menu }))["practice_menu"].size)
        .to eq 3
      with_category = valid.merge("practice_menu" => [menu.merge("category" => "technique")])
      expect(described_class.validate(with_category)).to be_nil
    end

    it "不正なcategoryはnil、合計61分は末尾を落として60分以内に収める" do
      bad = menu_item.merge("category" => "other")
      expect(described_class.validate(valid.merge("serve_receive" => sr, "practice_menu" => [bad]))).to be_nil
      menu = [30, 30, 6].map { |m| menu_item.merge("minutes" => m) }
      result = described_class.validate(valid.merge("serve_receive" => sr, "practice_menu" => menu))
      expect(result["practice_menu"].sum { |m| m["minutes"] }).to eq 60
    end
  end

  describe "serve_receive_month: true（技術別へのサーブ・レシーブ混入の除外）" do
    let(:sr) { { "highlights" => [], "issues" => [] } }

    def run(overrides)
      described_class.validate(valid.merge("serve_receive" => sr).merge(overrides), serve_receive_month: true)
    end

    it "サーブ・レシーブ固有の表現を含む技術別項目を除外する" do
      result = run("issues" => ["チキータからのレシーブミスが2本ありました", "逆横下回転が多い", "12ポイント失いました",
                                "フォアドライブの凡ミスが多い"],
                   "highlights" => ["ショートサーブの得点率が高い", "対上回転フォアドライブで得点しました"])
      expect(result["issues"]).to eq ["フォアドライブの凡ミスが多い"]
      expect(result["highlights"]).to eq ["対上回転フォアドライブで得点しました"]
    end

    it "技術名としての「サーブ」「サーブミス」や「改善のポイント」は残す" do
      kept = ["サーブで6点取れました", "サーブミスが3本ありました", "改善のポイントはバックツッツキです"]
      expect(run("issues" => kept)["issues"]).to eq kept
    end

    it "技術由来の練習提案からも除外するが、サーブ・レシーブ由来(category)は残す" do
      tech = { "title" => "ツッツキ", "reason" => "レシーブミスが多い", "minutes" => 10, "category" => "technique" }
      other = { "title" => "ドライブ", "reason" => "構成比60%", "minutes" => 10, "category" => "technique" }
      srm = { "title" => "サーブ", "reason" => "ショートサーブの得点率が高い", "minutes" => 10, "category" => "serve_receive" }
      menu = run("practice_menu" => [tech, other, srm])["practice_menu"]
      expect(menu.map { |m| m["title"] }).to eq %w[ドライブ サーブ]
    end

    it "全件が除外対象でも練習提案は空にしない" do
      tech = { "title" => "ツッツキ", "reason" => "レシーブミスが多い", "minutes" => 10, "category" => "technique" }
      expect(run("practice_menu" => [tech])["practice_menu"].size).to eq 1
    end

    it "語順の違う「ロングのサーブ」やナックル・ショートサーブも除外し、技術名の「対下回転」「サーブ」は残す" do
      result = run("issues" => ["ロングのサーブは失点が6点と多かったです", "ナックルサーブの失点が多いです",
                                "ショートサーブを見直したいです", "対下回転バックドライブの凡ミスが12本でした"],
                   "highlights" => ["ショートの配球が良かったです", "サーブで24点取れました"])
      expect(result["issues"]).to eq ["対下回転バックドライブの凡ミスが12本でした"]
      expect(result["highlights"]).to eq ["サーブで24点取れました"]
    end

    it "サーブ・レシーブ欄の良かった点から「レシーブミス」、課題から「レシーブエース」を除外する" do
      section = { "highlights" => ["チキータ → レシーブミスが6回あり", "ショートのサーブは19回で16得点"],
                  "issues" => ["レシーブエースが多い", "ロングのサーブは11回で6失点"] }
      result = run("serve_receive" => section)["serve_receive"]
      expect(result["highlights"]).to eq ["ショートのサーブは19回で16得点"]
      expect(result["issues"]).to eq ["ロングのサーブは11回で6失点"]
    end

    it "serve_receive_month が false（技術のみの月）では除外しない" do
      data = valid.merge("issues" => ["レシーブミスが多い"])
      expect(described_class.validate(data)["issues"]).to eq ["レシーブミスが多い"]
    end
  end

  describe "戦型・下回転などの一般的な語（技術別では残す）" do
    it "戦型名や「下回転」「上回転」を含む技術別の文を除外しない（サーブ・レシーブのある月でも）" do
      data = valid.merge("serve_receive" => { "highlights" => [], "issues" => [] },
                         "highlights" => ["前陣ミート型には4試合で全勝できました"],
                         "issues" => ["下回転への攻撃を安定させたいです", "カットマンに負け越しました"])
      result = described_class.validate(data, serve_receive_month: true)
      expect(result["highlights"]).to eq data["highlights"]
      expect(result["issues"]).to eq data["issues"]
    end
  end

  it "内部キー名(snake_case)が混入していたらnil" do
    menu = valid["practice_menu"].first
    expect(described_class.validate(valid.merge("issues" => ["own_errors_comparable がfalseです"]))).to be_nil
    expect(described_class.validate(valid.merge("summary" => "small_sample です"))).to be_nil
    leaked = menu.merge("reason" => "own_errors が多い")
    expect(described_class.validate(valid.merge("practice_menu" => [leaked]))).to be_nil
  end
end
