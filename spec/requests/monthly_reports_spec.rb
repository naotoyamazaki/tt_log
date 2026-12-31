require 'rails_helper'

RSpec.describe "MonthlyReports", type: :request do
  let(:user) { create(:user) }
  let(:ok_result) do
    body = { summary: "要約テキスト", highlights: ["良い点A"], issues: [],
             practice_menu: [{ title: "練習X", reason: "構成比60%", minutes: 10 }] }
    OpenaiClient::Result.new(content: body.to_json, usage: {}, duration_ms: 5)
  end

  before { travel_to Time.zone.local(2026, 12, 15, 12) }

  def create_matches(owner, count: 2)
    count.times do |i|
      match = create(:match_info, user: owner, match_date: Date.new(2026, 11, 3 + i))
      create(:score, match_info: match)
    end
  end

  context "未ログイン" do
    it "index/show/create いずれもリダイレクト" do
      get monthly_reports_path
      expect(response).to have_http_status(:redirect)
      get monthly_report_path("2026-11")
      expect(response).to have_http_status(:redirect)
      post monthly_reports_path, params: { month: "2026-11" }
      expect(response).to have_http_status(:redirect)
    end
  end

  context "ログイン済み" do
    before { login_as(user) }

    it "indexに完了試合のある月と状態バッジを表示する" do
      create_matches(user)
      get monthly_reports_path
      expect(response.body).to include("2026年11月", "未生成")
    end

    it "不正なmonthはindexへ" do
      ["2026-13", "abc", "2026-1", "2026-11-01"].each do |bad|
        get monthly_report_path(bad)
        expect(response).to redirect_to(monthly_reports_path)
      end
    end

    it "未来月はindexへ" do
      get monthly_report_path("2027-01")
      expect(response).to redirect_to(monthly_reports_path)
      post monthly_reports_path, params: { month: "2027-01" }
      expect(response).to redirect_to(monthly_reports_path)
    end

    it "未生成の月は生成ボタンを表示する" do
      create_matches(user)
      get monthly_report_path("2026-11")
      expect(response.body).to include("レポートを生成する", "この月のデータ")
    end

    it "1試合のみの月は生成不可メッセージ" do
      create_matches(user, count: 1)
      get monthly_report_path("2026-11")
      expect(response.body).not_to include("レポートを生成する")
      expect(response.body).to include("2試合以上")
    end

    it "サーブ・レシーブのある月は回転別・レシーブ・AIのサーブ・レシーブ欄・カテゴリ別提案を表示する" do
      create_matches(user)
      sr = create(:match_info, user: user, match_date: Date.new(2026, 11, 10), analysis_type: :serve_receive)
      3.times do |i|
        create(:serve_receive_pattern, match_info: sr, origin: :serve, serve_spins: [4, 0], won: false,
                                       sequence_number: i + 1)
        create(:serve_receive_pattern, match_info: sr, origin: :receive, won: true, sequence_number: i + 4)
      end
      body = { summary: "要約", highlights: ["技術の良い点"], issues: ["技術の課題X"],
               serve_receive: { highlights: ["SR良い点"], issues: ["SR課題"] },
               practice_menu: [{ title: "練習X", reason: "r", minutes: 10, category: "technique" },
                               { title: "練習Y", reason: "r", minutes: 10, category: "serve_receive" }] }
      allow(OpenaiClient).to receive(:chat)
        .and_return(OpenaiClient::Result.new(content: body.to_json, usage: {}, duration_ms: 5))
      post monthly_reports_path, params: { month: "2026-11" }
      get monthly_report_path("2026-11")
      expect(response.body).to include("サーブの回転別", "レシーブのパターン別", "逆横下回転", "失点率が高い",
                                       "得点率が高い", "使用3回以上", "技術・戦型別の課題", "SR良い点", "SR課題", "練習Y")
    end

    it "技術のみの月にはサーブ・レシーブの欄が出ない" do
      create_matches(user)
      allow(OpenaiClient).to receive(:chat).and_return(ok_result)
      post monthly_reports_path, params: { month: "2026-11" }
      get monthly_report_path("2026-11")
      expect(response.body).not_to include("サーブの回転別", "サーブ・レシーブの課題")
    end

    it "生成→再閲覧でAIを再呼び出ししない" do
      create_matches(user)
      allow(OpenaiClient).to receive(:chat).and_return(ok_result)
      post monthly_reports_path, params: { month: "2026-11" }
      expect(response).to redirect_to(monthly_report_path("2026-11"))
      get monthly_report_path("2026-11")
      expect(response.body).to include("要約テキスト", "練習X", "AIの提案であり", "最新のデータで生成済み")
      expect(OpenaiClient).to have_received(:chat).once
    end

    it "試合数が少ない注意書きは2試合の月だけ表示し、内部表記は画面に出さない" do
      create_matches(user)
      allow(OpenaiClient).to receive(:chat).and_return(ok_result)
      post monthly_reports_path, params: { month: "2026-11" }
      get monthly_report_path("2026-11")
      expect(response.body).to include("試合数が少ない月は")
      expect(response.body).not_to include("receive除く", "2026-11（")
    end

    it "3試合以上の月では試合数が少ない注意書きを出さない" do
      create_matches(user, count: 3)
      allow(OpenaiClient).to receive(:chat).and_return(ok_result)
      post monthly_reports_path, params: { month: "2026-11" }
      get monthly_report_path("2026-11")
      expect(response.body).to include("要約テキスト")
      expect(response.body).not_to include("試合数が少ない月は")
    end

    it "データ変更後は『更新あり』と古い内容の注意を表示し、再生成ボタンを出す" do
      create_matches(user)
      allow(OpenaiClient).to receive(:chat).and_return(ok_result)
      post monthly_reports_path, params: { month: "2026-11" }
      user.match_infos.first.scores.first.update!(score: 9)
      get monthly_report_path("2026-11")
      expect(response.body).to include("古い内容です", "最新データで再生成する")
      get monthly_reports_path
      expect(response.body).to include("更新あり")
    end

    it "生成失敗はflashで知らせ、保存しない" do
      create_matches(user)
      allow(OpenaiClient).to receive(:chat).and_return(OpenaiClient::Result.new(error_kind: "timeout"))
      post monthly_reports_path, params: { month: "2026-11" }
      follow_redirect!
      expect(response.body).to include("生成に失敗しました")
      expect(MonthlyReport.find_by(user: user).content).to be_nil
    end

    it "連続生成は間隔制限で拒否される" do
      create_matches(user)
      allow(OpenaiClient).to receive(:chat).and_return(OpenaiClient::Result.new(error_kind: "timeout"))
      2.times { post monthly_reports_path, params: { month: "2026-11" } }
      expect(OpenaiClient).to have_received(:chat).once
    end

    it "他ユーザーのレポートは見えず、自分の分も生成されない" do
      other = create(:user)
      create_matches(other)
      MonthlyReport.create!(user: other, month: Date.new(2026, 11, 1), content: { "summary" => "他人の要約" })
      get monthly_report_path("2026-11")
      expect(response.body).not_to include("他人の要約")
      allow(OpenaiClient).to receive(:chat)
      post monthly_reports_path, params: { month: "2026-11" }
      expect(OpenaiClient).not_to have_received(:chat)
    end
  end
end
