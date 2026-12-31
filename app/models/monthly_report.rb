# 月間レポート。content が NULL の行は「まだ一度も成功していない」ことを表す。
class MonthlyReport < ApplicationRecord
  belongs_to :user

  validates :month, presence: true

  # 現在の入力 fingerprint と保存値を比べた状態: :not_generated / :fresh / :stale
  def state_for(current_fingerprint)
    return :not_generated if content.blank?

    input_fingerprint == current_fingerprint ? :fresh : :stale
  end
end
