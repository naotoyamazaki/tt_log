require 'rails_helper'

RSpec.describe MonthlyReportGenerator do
  let(:user) { create(:user) }
  let(:month) { Date.new(2026, 11, 1) }
  let(:content) do
    { summary: "要約", highlights: ["良い点"], issues: ["課題"],
      practice_menu: [{ title: "練習", reason: "構成比60%", minutes: 10 }] }
  end
  let(:ok_result) { OpenaiClient::Result.new(content: content.to_json, usage: {}, duration_ms: 10) }
  let(:ng_result) { OpenaiClient::Result.new(error_kind: "timeout", duration_ms: 10) }

  before do
    travel_to Time.zone.local(2026, 12, 15, 12)
    2.times do |i|
      match = create(:match_info, user: user, match_date: Date.new(2026, 11, 3 + i))
      create(:score, match_info: match)
    end
  end

  def run
    described_class.call(user: user, month: month)
  end

  def report
    MonthlyReport.find_by(user: user, month: month)
  end

  context "成功時" do
    before { allow(OpenaiClient).to receive(:chat).and_return(ok_result) }

    it "保存しfingerprintを記録する" do
      expect(run).to eq :generated
      expect(report.content["summary"]).to eq "要約"
      expect(report.match_count).to eq 2
      expect(report.input_fingerprint).to eq MonthlyReportInputBuilder.new(user: user, month: month).fingerprint
      expect(report.generating_at).to be_nil
    end

    it "プロンプトに個人情報を含まず、feature/jsonを指定する" do
      run
      expect(OpenaiClient).to have_received(:chat).with(
        hash_including(feature: "monthly_report", json: true, max_completion_tokens: 1500, user: user)
      ) { |args| expect(args[:user_prompt]).not_to include("選手A") }
    end

    it "最新なら再度AIを呼ばない" do
      run
      expect(run).to eq :not_needed
      expect(OpenaiClient).to have_received(:chat).once
    end

    it "データ変更後（間隔経過後）は再生成できる" do
      run
      create(:score, match_info: user.match_infos.first, batting_style: :back_push)
      travel 2.minutes
      expect(run).to eq :generated
      expect(OpenaiClient).to have_received(:chat).twice
    end

    it "60秒未満の再生成は too_soon" do
      run
      create(:score, match_info: user.match_infos.first, batting_style: :back_push)
      expect(run).to eq :too_soon
    end
  end

  context "プロンプトの出し分け" do
    before { allow(OpenaiClient).to receive(:chat).and_return(ok_result) }

    it "技術のみの月は SYSTEM_PROMPT と完全一致し、トークン上限も1500のまま" do
      run
      expect(OpenaiClient).to have_received(:chat).with(
        hash_including(system: described_class::SYSTEM_PROMPT, max_completion_tokens: 1500)
      )
    end

    it "サーブ・レシーブのある月でAIが serve_receive を省略しても保存される" do
      sr = create(:match_info, user: user, match_date: Date.new(2026, 11, 10), analysis_type: :serve_receive)
      create(:serve_receive_pattern, match_info: sr)
      omitted = content.merge(practice_menu: [{ title: "練習", reason: "構成比60%", minutes: 10, category: "technique" }])
      allow(OpenaiClient).to receive(:chat)
        .and_return(OpenaiClient::Result.new(content: omitted.to_json, usage: {}, duration_ms: 10))
      expect(run).to eq :generated
      expect(report.content["practice_menu"].first["category"]).to eq "technique"
      expect(described_class::SERVE_RECEIVE_PROMPT).to include("必ず追加する")
    end

    it "サーブ・レシーブのある月は追加ルールを含み、トークン上限が2000になる" do
      sr = create(:match_info, user: user, match_date: Date.new(2026, 11, 10), analysis_type: :serve_receive)
      create(:serve_receive_pattern, match_info: sr)
      run
      expect(OpenaiClient).to have_received(:chat).with(
        hash_including(system: described_class::SYSTEM_PROMPT + described_class::SERVE_RECEIVE_PROMPT,
                       max_completion_tokens: 2000)
      )
    end
  end

  context "生成中にデータが変わった場合" do
    it "呼び出し前のfingerprintを保存し、完了後は更新ありになる" do
      allow(OpenaiClient).to receive(:chat) do
        create(:score, match_info: user.match_infos.first, batting_style: :back_push)
        ok_result
      end
      run
      current = MonthlyReportInputBuilder.new(user: user, month: month).fingerprint
      expect(report.state_for(current)).to eq :stale
    end
  end

  context "失敗時" do
    it "新規はcontentを保存せず last_failed_at を記録する" do
      allow(OpenaiClient).to receive(:chat).and_return(ng_result)
      expect(run).to eq :failed
      expect(report.content).to be_nil
      expect(report.last_failed_at).to be_present
      expect(report.generating_at).to be_nil
    end

    it "不正JSON・検証不合格は保存しない" do
      allow(OpenaiClient).to receive(:chat).and_return(OpenaiClient::Result.new(content: "not json"))
      expect(run).to eq :failed
      allow(OpenaiClient).to receive(:chat).and_return(OpenaiClient::Result.new(content: { summary: "x" }.to_json))
      travel 2.minutes
      expect(run).to eq :failed
      expect(report.content).to be_nil
    end

    it "既存の有効な保存結果は壊さない" do
      allow(OpenaiClient).to receive(:chat).and_return(ok_result)
      run
      old_fp = report.input_fingerprint
      create(:score, match_info: user.match_infos.first, batting_style: :back_push)
      allow(OpenaiClient).to receive(:chat).and_return(ng_result)
      travel 2.minutes
      expect(run).to eq :failed
      expect(report.content["summary"]).to eq "要約"
      expect(report.input_fingerprint).to eq old_fp
    end
  end

  context "制限" do
    before { allow(OpenaiClient).to receive(:chat).and_return(ok_result) }

    it "未来月は生成しない" do
      expect(described_class.call(user: user, month: Date.new(2027, 1, 1))).to eq :future
    end

    it "条件未達（1試合）は生成しない" do
      user.match_infos.last.destroy!
      expect(run).to eq :ineligible
      expect(OpenaiClient).not_to have_received(:chat)
    end

    it "日次上限に達したら生成しない" do
      5.times { AiUsageLog.create!(user_id: user.id, feature: "monthly_report", success: false) }
      expect(run).to eq :daily_limit
      expect(OpenaiClient).not_to have_received(:chat)
    end

    it "他リクエストが生成中(claim済み)なら busy" do
      MonthlyReport.create!(user: user, month: month, generating_at: Time.current)
      expect(run).to eq :busy
      expect(OpenaiClient).not_to have_received(:chat)
    end

    it "45秒を超えた古いclaimは再取得できる" do
      MonthlyReport.create!(user: user, month: month, generating_at: 50.seconds.ago)
      expect(run).to eq :generated
    end
  end
end
