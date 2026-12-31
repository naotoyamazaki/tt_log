# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[7.1].define(version: 2026_11_18_000003) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "plpgsql"

  create_table "ai_usage_logs", force: :cascade do |t|
    t.bigint "user_id"
    t.bigint "match_info_id"
    t.string "feature", null: false
    t.string "model"
    t.boolean "success", default: false, null: false
    t.string "error_kind"
    t.integer "duration_ms"
    t.integer "prompt_tokens"
    t.integer "completion_tokens"
    t.integer "total_tokens"
    t.datetime "created_at", null: false
    t.index ["user_id", "feature", "created_at"], name: "index_ai_usage_logs_on_user_id_and_feature_and_created_at"
  end

  create_table "games", force: :cascade do |t|
    t.bigint "match_info_id"
    t.integer "game_number"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "player_score"
    t.integer "opponent_score"
    t.integer "first_server"
    t.index ["match_info_id"], name: "index_games_on_match_info_id"
  end

  create_table "match_infos", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "player_id", null: false
    t.bigint "opponent_id", null: false
    t.date "match_date"
    t.string "match_name"
    t.text "memo"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "advice"
    t.integer "match_format", default: 5
    t.boolean "draft", default: false, null: false
    t.jsonb "partial_game_data"
    t.integer "analysis_type", default: 0, null: false
    t.integer "opponent_handedness"
    t.integer "opponent_racket"
    t.integer "opponent_rubber_forehand"
    t.integer "opponent_rubber_backhand"
    t.integer "opponent_playstyle"
    t.string "opponent_playstyle_other"
    t.datetime "advice_generating_at"
    t.datetime "advice_failed_at"
    t.index ["opponent_id"], name: "index_match_infos_on_opponent_id"
    t.index ["player_id"], name: "index_match_infos_on_player_id"
    t.index ["user_id"], name: "index_match_infos_on_user_id"
  end

  create_table "monthly_reports", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.date "month", null: false
    t.jsonb "content"
    t.string "input_fingerprint"
    t.integer "match_count"
    t.datetime "generated_at"
    t.datetime "generating_at"
    t.datetime "last_attempt_at"
    t.datetime "last_failed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id", "month"], name: "index_monthly_reports_on_user_id_and_month", unique: true
  end

  create_table "players", force: :cascade do |t|
    t.string "player_name"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "rallies", force: :cascade do |t|
    t.bigint "match_info_id", null: false
    t.bigint "game_id"
    t.integer "game_number", null: false
    t.integer "sequence_number", null: false
    t.integer "winner", null: false
    t.integer "batting_style", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "point_type", default: 0, null: false
    t.index ["game_id"], name: "index_rallies_on_game_id"
    t.index ["match_info_id", "game_number", "sequence_number"], name: "index_rallies_on_match_info_game_sequence", unique: true
    t.index ["match_info_id"], name: "index_rallies_on_match_info_id"
  end

  create_table "scores", force: :cascade do |t|
    t.bigint "match_info_id", null: false
    t.bigint "game_id"
    t.integer "score"
    t.integer "lost_score"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "batting_style", null: false
    t.integer "own_error_count", default: 0, null: false
    t.index ["game_id"], name: "index_scores_on_game_id"
    t.index ["match_info_id"], name: "index_scores_on_match_info_id"
  end

  create_table "serve_receive_patterns", force: :cascade do |t|
    t.bigint "match_info_id", null: false
    t.bigint "game_id"
    t.integer "game_number", null: false
    t.integer "sequence_number", null: false
    t.integer "origin", null: false
    t.integer "serve_length"
    t.integer "serve_spins", default: [], array: true
    t.integer "receive_style"
    t.integer "attack_style", null: false
    t.integer "decided_at", null: false
    t.boolean "won", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["game_id"], name: "index_serve_receive_patterns_on_game_id"
    t.index ["match_info_id", "game_number", "sequence_number"], name: "index_srp_on_match_info_game_sequence", unique: true
    t.index ["match_info_id"], name: "index_serve_receive_patterns_on_match_info_id"
  end

  create_table "users", force: :cascade do |t|
    t.string "email", null: false
    t.string "crypted_password"
    t.string "salt"
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "reset_password_token"
    t.datetime "reset_password_token_expires_at"
    t.datetime "reset_password_email_sent_at"
    t.integer "access_count_to_reset_password_page", default: 0
    t.string "remember_me_token"
    t.datetime "remember_me_token_expires_at"
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
  end

  add_foreign_key "ai_usage_logs", "users", on_delete: :nullify
  add_foreign_key "games", "match_infos"
  add_foreign_key "match_infos", "players"
  add_foreign_key "match_infos", "players", column: "opponent_id"
  add_foreign_key "match_infos", "users"
  add_foreign_key "monthly_reports", "users"
  add_foreign_key "rallies", "games"
  add_foreign_key "rallies", "match_infos"
  add_foreign_key "scores", "games"
  add_foreign_key "scores", "match_infos"
  add_foreign_key "serve_receive_patterns", "games"
  add_foreign_key "serve_receive_patterns", "match_infos"
end
