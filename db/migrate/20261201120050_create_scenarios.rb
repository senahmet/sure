# Renumbered from 20261201120000, which upstream also uses (for the Mercury
# sync start date). Databases that ran it under the old number already have
# the table, so creating it is skipped there.
class CreateScenarios < ActiveRecord::Migration[8.1]
  def change
    create_table :scenarios, id: :uuid, if_not_exists: true do |t|
      t.references :family, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.string :name
      t.string :color, null: false
      t.jsonb :levers, null: false, default: []

      t.timestamps
    end

    add_check_constraint :scenarios, "jsonb_typeof(levers) = 'array'", name: "chk_scenarios_levers_array", if_not_exists: true
  end
end
