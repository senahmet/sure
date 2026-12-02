class AddScenarioSettingsToFamilies < ActiveRecord::Migration[8.1]
  def change
    add_column :families, :scenario_cashflow_window_months, :integer, null: false, default: 12
    add_column :families, :scenario_baseline_annual_return, :decimal, precision: 5, scale: 2, null: false, default: 0

    add_check_constraint :families, "scenario_cashflow_window_months IN (3, 6, 12)",
                         name: "chk_families_scenario_cashflow_window_months"
    add_check_constraint :families, "scenario_baseline_annual_return >= -50 AND scenario_baseline_annual_return <= 100",
                         name: "chk_families_scenario_baseline_annual_return"
  end
end
