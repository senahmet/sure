require "test_helper"

class Scenario::SimulationTest < ActiveSupport::TestCase
  Flow = Scenario::Baseline::CategoryFlow

  # ₺1,000 in, ₺600 out: 400 saved a month.
  setup do
    families(:dylan_family).update!(currency: "USD")
    @baseline = Scenario::Baseline.new(families(:dylan_family), user: users(:family_admin), today: Date.new(2026, 12, 1))
    @baseline.stubs(:income_categories).returns([ Flow.new(key: "salary", name: "Salary", color: "#10A861", monthly: 1_000.to_d) ])
    @baseline.stubs(:expense_categories).returns([ Flow.new(key: "food", name: "Food", color: "#F79009", monthly: 600.to_d) ])
    @baseline.stubs(:annual_return).returns(0.to_d)

    @home = projection(:vacation_italy, target: 10_000)
    @car = projection(:emergency_fund, target: 2_000)
  end

  test "a goal gets the whole overridden savings every month until it is reached" do
    override = lever("kind" => "surplus", "amount" => 800, "start" => "2026-12")
    result = simulate([ override ], [ @home ]).result(@home)

    assert_equal [ 800 ], result.values.first(13).each_cons(2).map { |before, after| after - before }.uniq
    assert_equal 13, result.reach
  end

  test "an override only applies up to its end month" do
    override = lever("kind" => "surplus", "amount" => 800, "start" => "2027-01", "end" => "2027-02")

    assert_equal [ 0, 400, 1_200, 2_000, 2_400 ], simulate([ override ], [ @home ]).result(@home).values.first(5)
  end

  test "the baseline saves today's surplus even when the goal has no measurable pace" do
    assert_equal [ 0, 400, 800 ], simulate([], [ @home ]).result(@home).values.first(3)
  end

  test "goals share one pool instead of each getting all of it" do
    simulation = simulate([], [ @home, @car ])

    assert_equal [ 0, 200, 400 ], simulation.result(@home).values.first(3)
    assert_equal [ 0, 200, 400 ], simulation.result(@car).values.first(3)
  end

  test "every kind of change is split by the shares" do
    split = percent(@home => 75, @car => 25)
    extra = lever("kind" => "extra", "amount" => 400, "freq" => "monthly", "start" => "2026-12")
    expense = lever("kind" => "expense", "amount" => 200, "freq" => "monthly", "start" => "2026-12")
    cut = lever("kind" => "cut", "category_id" => "food", "pct" => 50, "start" => "2026-12")

    { extra => 800, expense => 200, cut => 700 }.each do |change, pool|
      simulation = simulate([ change ], [ @home, @car ], split)
      assert_equal pool * 0.75, simulation.result(@home).values[1], change.kind
      assert_equal pool * 0.25, simulation.result(@car).values[1], change.kind
    end
  end

  test "a reached goal's share, and what it had no room for, moves to the others" do
    simulation = simulate([], [ @home, @car ], percent(@home => 25, @car => 75))

    # The car needs 2,000 at 300 a month: 200 is left to fill in month 7.
    assert_equal 7, simulation.result(@car).reach
    assert_equal 2_000, simulation.result(@car).values.last
    assert_equal [ 600, 800, 1_200 ], simulation.result(@home).values[6..8]
    assert_equal 2_800, simulation.result(@home).values[7] + simulation.result(@car).values[7]
  end

  test "one-off money can go to a single goal, with the excess split" do
    bonus = { "kind" => "extra", "amount" => 1_000, "freq" => "once", "start" => "2026-12" }

    assert_equal [ 700, 700 ], values_after([ lever(bonus) ], 1)
    assert_equal [ 1_200, 200 ], values_after([ lever(bonus.merge("into_goal_id" => @home.id)) ], 1)
    assert_equal [ 1_400, 2_000 ], values_after([ lever(bonus.merge("amount" => 3_000, "into_goal_id" => @car.id)) ], 1)
    assert_equal [ 700, 700 ], values_after([ lever(bonus.merge("into_goal_id" => "gone")) ], 1)
  end

  test "a loan for one goal doesn't count toward another, whose savings then carry the repayments" do
    loan = lever("kind" => "loan", "goal_id" => @car.id, "amount" => 2_000, "rate" => 0, "rate_period" => "yearly", "term" => 20, "start" => "2026-12")
    simulation = simulate([ loan ], [ @home, @car ])

    assert_equal 0, simulation.result(@car).reach
    # 400 in the month of the purchase, then 100 a month goes to the loan.
    assert_equal [ 0, 400, 700, 1_000 ], simulation.result(@home).values.first(4)
  end

  test "a shortfall comes out of the goals' savings and is paid back before saving again" do
    spend = lever("kind" => "expense", "amount" => 1_000, "freq" => "once", "start" => "2027-01")
    simulation = simulate([ spend ], [ @home, @car ])

    # 400 saved, then 600 short: 400 is all there is, and 200 is still owed.
    assert_equal [ 0, 200, 0, 100, 300 ], simulation.result(@home).values.first(5)
    assert_equal 1, simulation.shortfall_month
    assert_equal 1, simulation.overdrawn_month
    assert_nil simulate([], [ @home, @car ]).shortfall_month
  end

  test "a shortfall one goal can't cover comes out of the other" do
    home = projection(:vacation_italy, target: 10_000, current: 5_000)
    pause = lever("kind" => "pause", "pct" => 100, "start" => "2026-12", "end" => "2027-02")
    simulation = simulate([ pause ], [ home, @car ])

    assert_equal [ 5_000, 4_400, 3_800, 3_200, 3_400 ], simulation.result(home).values.first(5)
    assert_equal [ 0, 0, 0, 0, 200 ], simulation.result(@car).values.first(5)
    assert_equal 0, simulation.shortfall_month
    assert_nil simulation.overdrawn_month
  end

  test "each goal earns the return on its own balance" do
    @baseline.stubs(:annual_return).returns(12.to_d)
    home = projection(:vacation_italy, target: 10_000, current: 1_000)

    assert_equal 1_410, simulate([], [ home ]).result(home).values[1]
  end

  test "a goal already reached takes nothing" do
    done = projection(:emergency_fund, target: 2_000, current: 2_500)
    simulation = simulate([], [ @home, done ])

    assert_equal 0, simulation.result(done).reach
    assert_equal 2_500, simulation.result(done).values.last
    assert_equal 400, simulation.result(@home).values[1]
  end

  private
    def projection(goal, target:, current: 0)
      goal = goals(goal).dup.tap { |copy| copy.id = goals(goal).id }
      goal.stubs(:target_amount_money).returns(Money.new(target, "USD"))
      goal.stubs(:progress_amount_money).returns(Money.new(current, "USD"))
      goal.stubs(:pace_measurable?).returns(false)
      Scenario::Projection.new(@baseline, goal)
    end

    def lever(attributes) = Scenario::Lever.from_h(attributes)

    def percent(shares)
      Scenario::Allocation.new(mode: "percent", shares: shares.transform_keys(&:id))
    end

    def simulate(levers, projections, allocation = Scenario::Allocation.new)
      Scenario::Simulation.new(@baseline, projections, levers, allocation)
    end

    def values_after(levers, month)
      simulation = simulate(levers, [ @home, @car ])
      [ @home, @car ].map { |goal| simulation.result(goal).values[month] }
    end
end
