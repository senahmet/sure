require "test_helper"

class Scenario::PurchaseTest < ActiveSupport::TestCase
  Flow = Scenario::Baseline::CategoryFlow

  setup do
    families(:dylan_family).update!(currency: "USD")
    @analysis = Scenario::Analysis.new(families(:dylan_family), user: users(:family_admin), today: Date.new(2026, 12, 1))
    @baseline = @analysis.baseline
    @baseline.stubs(:income_categories).returns([ Flow.new(key: "salary", name: "Salary", color: "#10A861", monthly: 100_000.to_d) ])
    @baseline.stubs(:expense_categories).returns([ Flow.new(key: "food", name: "Food", color: "#F79009", monthly: 40_000.to_d) ])
    @baseline.stubs(:annual_return).returns(0.to_d)

    # A ₺4M home, ₺1M saved, ₺60K a month going into it.
    @goal = goals(:vacation_italy)
    @goal.stubs(:target_amount_money).returns(Money.new(4_000_000, "USD"))
    @goal.stubs(:progress_amount_money).returns(Money.new(1_000_000, "USD"))
    @baseline.stubs(:goals).returns([ @goal ])
  end

  test "buys in the first month the repayment fits the monthly savings, borrowing the rest of the target" do
    plan = plan_for("down_pct" => 20)

    # 3.8% a month over 180 months costs about 3.805% of the loan a month, so
    # ₺60K of monthly savings carries at most ~₺1.577M: savings must reach
    # ₺2.423M, which takes 24 months at ₺60K.
    assert_equal 24, plan.month
    assert_equal 2_440_000, plan.savings
    assert_equal 1_560_000, plan.loan
    assert_in_delta 59_351, plan.payment, 5
    assert_operator plan.payment, :<=, 60_000
  end

  test "waits for the minimum down payment" do
    plan = plan_for("down_pct" => 70)

    assert_equal 30, plan.month
    assert_equal 1_200_000, plan.loan
  end

  test "never buys before the earliest month" do
    assert_equal 40, plan_for("down_pct" => 0, "start" => "2030-04").month
  end

  test "a loan that would never fit the monthly savings is not affordable" do
    @baseline.stubs(:expense_categories).returns([ Flow.new(key: "food", name: "Food", color: "#F79009", monthly: 100_000.to_d) ])

    assert_nil plan_for("down_pct" => 20)
    assert_empty @analysis.effective_levers(scenario_with("down_pct" => 20))
  end

  test "when savings alone get there first, the purchase needs no loan" do
    # 1M + 60K × 50 covers the 4M before the earliest month allowed.
    plan = plan_for("down_pct" => 20, "start" => "2031-06")

    assert_equal 54, plan.month
    assert_equal 0, plan.loan
    assert_equal 0, plan.payment
  end

  test "the scenario reaches the goal in the purchase month and repays the loan after it" do
    scenario = scenario_with("down_pct" => 20)
    loan = @analysis.effective_levers(scenario).sole

    assert_equal "loan", loan.kind
    assert loan.funds_goal?(@goal)
    assert_equal "2028-12", loan.start
    assert_equal 1_560_000, loan.amount
    assert_equal 24, @analysis.scenario_result(scenario, @goal).reach
    assert_equal 4_000_000, @analysis.scenario_result(scenario, @goal).target
    assert_in_delta(-59_351, @analysis.cashflow(scenario, 25).surplus - @baseline.monthly_surplus, 5)
  end

  test "other changes in the scenario move the purchase" do
    extra = { "id" => "extra", "kind" => "extra", "amount" => 20_000, "freq" => "monthly", "start" => "2026-12" }

    assert_operator @analysis.purchase_plan(scenario_with({ "down_pct" => 20 }, extra), purchase_lever).month, :<, 24
  end

  test "one-off income the month after doesn't make a repayment affordable" do
    bonus = { "id" => "bonus", "kind" => "extra", "amount" => 200_000, "freq" => "once", "start" => "2027-02" }
    # Without the bonus, month 24; its 200K brings that forward by at most 4.
    assert_equal 21, @analysis.purchase_plan(scenario_with({ "down_pct" => 20 }, bonus), purchase_lever).month
  end

  test "a second purchase only counts on what the first one's repayments leave" do
    car = goals(:emergency_fund)
    car.stubs(:target_amount_money).returns(Money.new(1_000_000, "USD"))
    car.stubs(:progress_amount_money).returns(Money.new(300_000, "USD"))
    @baseline.stubs(:goals).returns([ @goal, car ])
    buy_car = { "id" => "car", "kind" => "purchase", "goal_id" => car.id, "down_pct" => 20, "rate" => 3.8, "rate_period" => "monthly", "term" => 60 }
    scenario = scenario_with({ "down_pct" => 20 }, buy_car)
    car_plan, home_plan = scenario.lever_objects.map { |lever| @analysis.purchase_plan(scenario, lever) }

    assert_equal 0, car_plan.month
    assert_operator home_plan.payment, :<=, 60_000
    (0..180).each { |month| assert_operator @analysis.cashflow(scenario, month).surplus, :>=, 0, "month #{month}" }
    assert_equal %w[car home], @analysis.effective_levers(scenario).map(&:id)
  end

  test "a purchase waits longer when its goal only gets part of the savings" do
    other = goals(:emergency_fund)
    other.stubs(:target_amount_money).returns(Money.new(9_000_000, "USD"))
    other.stubs(:progress_amount_money).returns(Money.new(0, "USD"))
    @baseline.stubs(:goals).returns([ @goal, other ])
    scenario = scenario_with("down_pct" => 20)

    # 30K a month instead of 60K.
    assert_equal 48, @analysis.purchase_plan(scenario, purchase_lever).month
    scenario.allocation = { "mode" => "amount", "shares" => { @goal.id => 45_000, other.id => 15_000 } }
    assert_equal 32, @analysis.purchase_plan(scenario, purchase_lever).month
  end

  test "a purchase is valid only with a goal and a down payment within range" do
    assert purchase_lever.valid?
    assert_includes Scenario::Lever.from_h(purchase_lever.to_h.merge("goal_id" => "")).errors, :goal
    assert_includes Scenario::Lever.from_h(purchase_lever.to_h.merge("down_pct" => 120)).errors, :down_pct
  end

  test "build picks the goal being looked at" do
    lever = Scenario::Lever.build("purchase", baseline: @baseline, goal_id: @goal.id)

    assert_equal @goal.id.to_s, lever.goal_id
    assert lever.valid?
  end

  private
    def purchase_lever(attrs = {})
      Scenario::Lever.from_h({ "id" => "home", "kind" => "purchase", "goal_id" => @goal.id, "down_pct" => 20,
                               "rate" => 3.8, "rate_period" => "monthly", "term" => 180 }.merge(attrs))
    end

    def scenario_with(attrs, *others)
      families(:dylan_family).scenarios.new(color: "#2E90FA", levers: others + [ purchase_lever(attrs).to_h ])
    end

    def plan_for(attrs)
      @analysis.purchase_plan(scenario_with(attrs), purchase_lever(attrs))
    end
end
