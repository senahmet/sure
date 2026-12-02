class CreateScenarios < ActiveRecord::Migration[8.1]
  def change
    create_table :scenarios, id: :uuid do |t|
      t.references :family, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.string :name
      t.string :color, null: false
      t.jsonb :levers, null: false, default: []

      t.timestamps
    end

    add_check_constraint :scenarios, "jsonb_typeof(levers) = 'array'", name: "chk_scenarios_levers_array"
  end
end
