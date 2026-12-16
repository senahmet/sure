require "test_helper"

class Scenario::BaselineTest < ActiveSupport::TestCase
  Flow = Scenario::Baseline::CategoryFlow

  setup do
    @family = families(:dylan_family)
    @savings = @family.categories.create!(name: "Investments and Savings", color: "#10A861", lucide_icon: "piggy-bank")
    @baseline = Scenario::Baseline.new(@family, user: users(:family_admin))
    @baseline.stubs(:category_flows).with(:income).returns([
      Flow.new(key: "salary", name: "Salary", color: "#10A861", monthly: 100_000.to_d),
      Flow.new(key: @savings.id, name: @savings.name, color: @savings.color, monthly: 5_000.to_d)
    ])
    @baseline.stubs(:category_flows).with(:expense).returns([
      Flow.new(key: "food", name: "Food", color: "#F79009", monthly: 40_000.to_d),
      Flow.new(key: @savings.id, name: @savings.name, color: @savings.color, monthly: 60_000.to_d),
      Flow.new(key: "other_investments", name: "Other investments", color: "#000000", monthly: 1_000.to_d)
    ])
  end

  test "money put into savings categories counts as savings, not spending" do
    @family.update!(scenario_savings_category_ids: [ @savings.id ])

    assert_equal 100_000, @baseline.monthly_income
    assert_equal 40_000, @baseline.monthly_expenses
    assert_equal 60_000, @baseline.monthly_surplus
    assert_equal 61_000, @baseline.monthly_set_aside
    assert_equal [ "food" ], @baseline.expense_categories.map(&:key)
  end

  test "without savings categories only investment transfers are savings" do
    assert_equal 105_000, @baseline.monthly_income
    assert_equal 100_000, @baseline.monthly_expenses
    assert_equal 5_000, @baseline.monthly_surplus
  end
end
