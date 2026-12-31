class CreateMonthlyReports < ActiveRecord::Migration[7.1]
  def change
    create_table :monthly_reports do |t|
      t.references :user, null: false, foreign_key: true, index: false
      t.date :month, null: false
      t.jsonb :content
      t.string :input_fingerprint
      t.integer :match_count
      t.datetime :generated_at
      t.datetime :generating_at
      t.datetime :last_attempt_at
      t.datetime :last_failed_at
      t.timestamps
    end
    add_index :monthly_reports, [:user_id, :month], unique: true
  end
end
