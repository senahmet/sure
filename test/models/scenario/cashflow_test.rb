require "test_helper"

class Scenario::CashflowTest < ActiveSupport::TestCase
  Flow = Scenario::Baseline::CategoryFlow

  setup do
    @today = Date.new(2026, 12, 15)
    @baseline = Scenario::Baseline.new(families(:dylan_family), user: users(:family_admin), today: @today)
    @baseline.stubs(:income_categories).returns([ Flow.new(key: "salary", name: "Salary", color: "#10A861", monthly: 1_000.to_d) ])
    @baseline.stubs(:expense_categories).returns([ Flow.new(key: "food", name: "Food", color: "#F79009", monthly: 400.to_d) ])
  end

  test "a surplus override replaces the baseline savings while it is active" do
    override = lever("kind" => "surplus", "amount" => 900, "start" => "2027-01", "end" => "2027-02")

    assert_equal [ 600, 900, 900, 600 ], (0..3).map { |month| surplus([ override ], month) }
  end

  test "a lower or negative override shows up as spending" do
    override = lever("kind" => "surplus", "amount" => -200, "start" => "2026-12")
    flows = Scenario::Cashflow.new(@baseline, [ override ], 0)

    assert_equal(-200, flows.surplus)
    line = flows.expense_lines.find(&:scenario)
    assert_equal 800, line.amount
    assert_equal I18n.t("scenarios.cashflow.surplus_adjustment"), line.name
    assert_empty flows.income_lines.select(&:scenario)
  end

  test "other changes still stack on top of the override" do
    override = lever("kind" => "surplus", "amount" => 900, "start" => "2026-12")
    extra = lever("kind" => "extra", "amount" => 100, "freq" => "monthly", "start" => "2026-12")
    cut = lever("kind" => "cut", "category_id" => "food", "pct" => 50, "start" => "2026-12")

    assert_equal 1_200, surplus([ override, extra, cut ], 0)
  end

  test "an override equal to the baseline adds no lines" do
    flows = Scenario::Cashflow.new(@baseline, [ lever("kind" => "surplus", "amount" => 600, "start" => "2026-12") ], 0)

    assert_empty flows.income_lines.select(&:scenario) + flows.expense_lines.select(&:scenario)
  end

  private
    def lever(attributes)
      Scenario::Lever.from_h(attributes)
    end

    def surplus(levers, month)
      Scenario::Cashflow.new(@baseline, levers, month).surplus
    end
end
