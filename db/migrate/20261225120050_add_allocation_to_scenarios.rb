# How a scenario splits monthly savings between goals. An empty object means
# the default: an equal share for every goal still being saved for.
class AddAllocationToScenarios < ActiveRecord::Migration[8.1]
  def change
    add_column :scenarios, :allocation, :jsonb, null: false, default: {}
    add_check_constraint :scenarios, "jsonb_typeof(allocation) = 'object'", name: "chk_scenarios_allocation_object"
  end
end
