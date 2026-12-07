require 'rails_helper'

RSpec.describe MonthlyReportInputBuilder do
  let(:user) { create(:user) }
  let(:month) { Date.new(2026, 11, 1) }
  let(:builder) { described_class.new(user: user, month: month) }

  before { travel_to Time.zone.local(2026, 12, 15, 12) }

  def technique_match(date:, own_errors: 0, created_at: Time.zone.local(2026, 11, 20), **attrs)
    match = create(:match_info, user: user, match_date: date, created_at: created_at, **attrs)
    create(:game, match_info: match, player_score: 11, opponent_score: 5)
    create(:score, match_info: match, batting_style: :fore_drive_vs_topspin, score: 6, lost_score: 2,
                   own_error_count: own_errors)
    create(:score, match_info: match, batting_style: :back_push, score: 4, lost_score: 1)
    match
  end

  def serve_receive_match(date:)
    match = create(:match_info, user: user, match_date: date, analysis_type: :serve_receive)
    game = create(:game, match_info: match, player_score: 5, opponent_score: 11)
    create(:serve_receive_pattern, match_info: match, game: game)
    match
  end

  describe "#eligible?" do
    it "分析可能な試合が1試合なら生成不可" do
      technique_match(date: Date.new(2026, 11, 3))
      expect(builder).not_to be_eligible
    end

    it "技術とSRの混在で合計2試合なら生成可" do
      technique_match(date: Date.new(2026, 11, 3))
      serve_receive_match(date: Date.new(2026, 11, 4))
      expect(builder).to be_eligible
    end

    it "データの無い試合・下書きは数えない" do
      technique_match(date: Date.new(2026, 11, 3))
      create(:match_info, user: user, match_date: Date.new(2026, 11, 5))
      technique_match(date: Date.new(2026, 11, 6), draft: true)
      expect(builder).not_to be_eligible
    end
  end

  describe "#input" do
    before do
      technique_match(date: Date.new(2026, 11, 3), own_errors: 2)
      serve_receive_match(date: Date.new(2026, 11, 4))
    end

    it "勝敗・技術構成比・SRを分母を分けて集計する" do
      current = builder.input[:current]
      expect(current[:results]).to eq(win: 1, lose: 1, unknown: 0)
      expect(current[:technique_shares][:match_count]).to eq 1
      expect(current[:technique_shares][:items].first).to include(technique: "対上回転フォアドライブ", share: 60)
      expect(current[:serve_receive]).to include(match_count: 1, point_count: 1)
    end

    it "SRに回転別と失点の多いパターンが入り、技術のみの月ではSRがnil" do
      create(:serve_receive_pattern, match_info: user.match_infos.find_by(analysis_type: :serve_receive),
                                     origin: :serve, serve_spins: [2], won: false, sequence_number: 2)
      sr = described_class.new(user: user, month: month).input[:current][:serve_receive]
      expect(sr[:serve_spins].map { |s| s[:label] }).to include("ナックル")
      expect(sr[:serve_weak_patterns].first).to include(:label, :lost_score)
      expect(sr[:receive_weak_patterns]).to be_an(Array)
      expect(described_class.new(user: user, month: Date.new(2026, 10, 1)).input[:current][:serve_receive]).to be_nil
    end

    it "月は「2026年11月」形式で、基準の文言に receive を含まない" do
      current = builder.input[:current]
      expect(current[:month]).to eq "2026年11月"
      expect(current[:technique_shares][:basis]).to eq "自分の全得点に占める割合"
      expect(current[:technique_shares][:basis]).not_to include("receive")
    end

    it "分析可能な試合が2試合以下なら small_sample、3試合以上なら false" do
      expect(builder.input[:current][:small_sample]).to be(true)
      technique_match(date: Date.new(2026, 11, 8))
      expect(described_class.new(user: user, month: month).input[:current][:small_sample]).to be(false)
    end

    it "前月が無ければ比較なし(nil)" do
      expect(builder.input[:previous_month]).to be_nil
    end

    it "勝敗不明・戦型未設定を0や敗北にせず別カウントする" do
      create(:match_info, user: user, match_date: Date.new(2026, 11, 7)).tap do |m|
        create(:score, match_info: m, batting_style: :fore_push)
      end
      current = builder.input[:current]
      expect(current[:results][:unknown]).to eq 1
      expect(current[:opponent_playstyles][:unset_match_count]).to eq 3
      expect(current[:opponent_playstyles][:items]).to eq []
    end

    it "個人情報(選手名・メモ)を含まない" do
      json = builder.input.to_json
      expect(json).not_to include("選手A", "選手B", "テストメモ", user.email)
    end
  end

  describe "凡ミスの記録導入前後" do
    it "導入前に作成された試合は凡ミス集計から除外する" do
      technique_match(date: Date.new(2026, 11, 3), own_errors: 3)
      technique_match(date: Date.new(2026, 11, 4), own_errors: 9, created_at: Time.zone.local(2026, 11, 1))
      errors = builder.input[:current][:own_errors]
      expect(errors).to include(match_count: 1, excluded_unrecorded_match_count: 1, total: 3)
    end

    it "全て導入前なら own_errors は nil（ミスなしと解釈しない）" do
      technique_match(date: Date.new(2026, 11, 3), created_at: Time.zone.local(2026, 11, 1))
      expect(builder.input[:current][:own_errors]).to be_nil
    end

    it "前月が導入前を含む場合は凡ミス比較不可" do
      technique_match(date: Date.new(2026, 11, 3))
      technique_match(date: Date.new(2026, 10, 3), created_at: Time.zone.local(2026, 10, 3))
      expect(builder.input[:previous_month][:own_errors_comparable]).to be(false)
    end

    it "両月とも導入後なら比較可能" do
      technique_match(date: Date.new(2026, 11, 3))
      technique_match(date: Date.new(2026, 10, 3), created_at: Time.zone.local(2026, 11, 15))
      expect(builder.input[:previous_month][:own_errors_comparable]).to be(true)
    end
  end

  describe "#fingerprint" do
    let!(:first) { technique_match(date: Date.new(2026, 11, 3)) }
    let!(:second) { technique_match(date: Date.new(2026, 11, 4)) }
    let(:base) { builder.fingerprint }

    def fresh_fingerprint
      described_class.new(user: user, month: month).fingerprint
    end

    it "変更が無ければ同じ値" do
      expect(fresh_fingerprint).to eq base
    end

    it "試合の追加で変わる" do
      base
      technique_match(date: Date.new(2026, 11, 8))
      expect(fresh_fingerprint).not_to eq base
    end

    it "スコア編集で変わる" do
      base
      first.scores.first.update!(score: 9)
      expect(fresh_fingerprint).not_to eq base
    end

    it "削除で変わる" do
      base
      second.destroy!
      expect(fresh_fingerprint).not_to eq base
    end

    it "別の月への日付移動で変わる" do
      base
      second.update!(match_date: Date.new(2026, 10, 30))
      expect(fresh_fingerprint).not_to eq base
    end

    it "下書き完了で変わる" do
      draft = technique_match(date: Date.new(2026, 11, 9), draft: true)
      before_fp = fresh_fingerprint
      draft.update!(draft: false)
      expect(fresh_fingerprint).not_to eq before_fp
    end

    it "前月データの変更で変わる" do
      prev = technique_match(date: Date.new(2026, 10, 3))
      before_fp = fresh_fingerprint
      prev.scores.first.update!(score: 1)
      expect(fresh_fingerprint).not_to eq before_fp
    end

    it "分析に影響しない項目（メモ）の変更では変わらない" do
      base
      first.update!(memo: "変更したメモ")
      expect(fresh_fingerprint).to eq base
    end

    it "他ユーザーの試合には影響されない" do
      base
      create(:match_info, match_date: Date.new(2026, 11, 3))
      expect(fresh_fingerprint).to eq base
    end
  end
end
