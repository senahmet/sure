class AddScenarioSavingsCategoriesToFamilies < ActiveRecord::Migration[8.1]
  def change
    add_column :families, :scenario_savings_category_ids, :uuid, array: true, null: false, default: []
  end
end
