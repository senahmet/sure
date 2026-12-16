require "test_helper"

class Scenario::ProjectionTest < ActiveSupport::TestCase
  Flow = Scenario::Baseline::CategoryFlow

  setup do
    @today = Date.new(2026, 12, 1)
    @baseline = Scenario::Baseline.new(families(:dylan_family), user: users(:family_admin), today: @today)
    @baseline.stubs(:income_categories).returns([ Flow.new(key: "salary", name: "Salary", color: "#10A861", monthly: 1_000.to_d) ])
    @baseline.stubs(:expense_categories).returns([ Flow.new(key: "food", name: "Food", color: "#F79009", monthly: 400.to_d) ])
    @baseline.stubs(:annual_return).returns(0.to_d)

    @goal = goals(:vacation_italy)
    @goal.stubs(:target_amount_money).returns(Money.new(1_000, "USD"))
    @goal.stubs(:progress_amount_money).returns(Money.new(0, "USD"))
    @goal.stubs(:pace_measurable?).returns(true)
    @goal.stubs(:pace_money).returns(Money.new(100, "USD"))
    families(:dylan_family).update!(currency: "USD")

    @projection = Scenario::Projection.new(@baseline, @goal)
  end

  test "baseline grows at the goal's pace" do
    result = @projection.baseline_result

    assert_equal 10, result.reach
    assert_equal 100, result.values[1]
  end

  test "extra income reaches the goal sooner" do
    lever = Scenario::Lever.from_h("kind" => "extra", "amount" => 100, "freq" => "monthly", "start" => "2026-12")

    assert_equal 5, @projection.run([ lever ]).reach
  end

  test "spending cuts apply to the chosen category" do
    lever = Scenario::Lever.from_h("kind" => "cut", "category_id" => "food", "pct" => 50, "start" => "2026-12")

    assert_equal 200, Scenario::Cashflow.new(@baseline, [ lever ], 0).surplus - @baseline.monthly_surplus
    assert_equal 4, @projection.run([ lever ]).reach
  end

  test "an income pause stops baseline income" do
    lever = Scenario::Lever.from_h("kind" => "pause", "pct" => 100, "start" => "2026-12", "end" => "2027-01")

    assert_equal(-400, Scenario::Cashflow.new(@baseline, [ lever ], 0).surplus)
    assert_equal 0, Scenario::Cashflow.new(@baseline, [ lever ], 2).baseline_income - 1_000
  end

  test "a raise shows as its own scenario line" do
    lever = Scenario::Lever.from_h("kind" => "salary", "pct" => 10, "start" => "2026-12")
    flows = Scenario::Cashflow.new(@baseline, [ lever ], 0)

    assert_equal 1_100, flows.income
    assert_equal [ 100 ], flows.income_lines.select(&:scenario).map(&:amount)
  end

  test "a loan's money counts toward the goal when it arrives, then payments slow it" do
    lever = Scenario::Lever.from_h("kind" => "loan", "amount" => 500, "rate" => 0, "rate_period" => "yearly", "term" => 10, "start" => "2026-12")
    result = @projection.run([ lever ])

    assert_equal 600, result.values[1]
    assert_equal 650, result.values[2]
    assert_equal 9, result.reach
  end

  test "a loan for this goal counts toward it in the month it is drawn and its repayments don't slow it" do
    lever = Scenario::Lever.from_h("kind" => "loan", "goal_id" => @goal.id, "amount" => 500, "down" => 300, "rate" => 0, "rate_period" => "yearly", "term" => 10, "start" => "2027-02")
    result = @projection.run([ lever ])

    assert_equal [ 0, 100, 700, 800, 900, 1_000 ], result.values.first(6)
    assert_equal 5, result.reach
  end

  test "a mortgage covers its share of a home goal, so savings only fill the rest" do
    @goal.stubs(:target_amount_money).returns(Money.new(4_000_000, "USD"))
    @goal.stubs(:progress_amount_money).returns(Money.new(1_000_000, "USD"))
    @goal.stubs(:pace_money).returns(Money.new(30_000, "USD"))
    mortgage = Scenario::Lever.from_h("kind" => "loan", "goal_id" => @goal.id, "amount" => 2_000_000, "rate" => 3.8, "rate_period" => "monthly", "term" => 180, "start" => "2028-03")

    # Savings alone take 100 months; with the loan, 1M + 30K × 34 + 2M ≥ 4M.
    assert_equal 100, @projection.baseline_result.reach
    assert_equal 34, @projection.run([ mortgage ]).reach
    assert_equal 4_000_000, @projection.target
  end

  test "a loan for another goal adds no cash here, but its repayments do slow this goal" do
    lever = Scenario::Lever.from_h("kind" => "loan", "goal_id" => "another-goal", "amount" => 500, "down" => 300, "rate" => 0, "rate_period" => "yearly", "term" => 10, "start" => "2026-12")
    result = @projection.run([ lever ])

    assert_equal [ 0, 100, 150, 200 ], result.values.first(4)
  end

  test "a loan for a goal is not household cash" do
    lever = Scenario::Lever.from_h("kind" => "loan", "goal_id" => @goal.id, "amount" => 500, "down" => 300, "rate" => 0, "rate_period" => "yearly", "term" => 10, "start" => "2026-12")

    assert_equal @baseline.monthly_surplus, Scenario::Cashflow.new(@baseline, [ lever ], 0).surplus
    assert_equal [ 50 ], Scenario::Cashflow.new(@baseline, [ lever ], 1).expense_lines.select(&:scenario).map(&:amount)
    assert_empty Scenario::Cashflow.new(@baseline, [ lever ], 1, goal: @goal).expense_lines.select(&:scenario)
  end
end
