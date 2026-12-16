require "test_helper"

class Scenario::AnalysisTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @analysis = Scenario::Analysis.new(@family, user: users(:family_admin))
  end

  test "a sale of an account that is no longer an asset is left out of every calculation" do
    scenario = @family.scenarios.new(color: "#2E90FA", levers: [
      { "id" => "keep", "kind" => "extra", "amount" => 100, "freq" => "monthly", "start" => Date.current.strftime("%Y-%m") },
      { "id" => "gone", "kind" => "sell", "account_id" => SecureRandom.uuid, "amount" => 50_000, "start" => 3.months.from_now.strftime("%Y-%m") }
    ])
    gone = scenario.lever_objects.last

    assert gone.missing_reference?(@analysis.baseline)
    assert_equal [ "keep" ], @analysis.effective_levers(scenario).map(&:id)
    assert_equal 0, @analysis.reference_month(scenario)
    assert_equal 0, @analysis.lever_impact(gone)
    assert_equal @analysis.cashflow(scenario, 3).surplus,
                 Scenario::Cashflow.new(@analysis.baseline, [ scenario.lever_objects.first ], 3).surplus
  end

  test "charts end at the last month a line reaches the goal" do
    assert_equal 6, @analysis.x_max_for([ 2, 4 ])
    assert_equal 21, @analysis.x_max_for([ 10, 20 ])
    assert_equal Scenario::Projection::HORIZON_MONTHS, @analysis.x_max_for([ 10, nil ])
  end

  test "stats describe a month before the goal is reached" do
    scenario = @family.scenarios.new(color: "#2E90FA", levers: [
      { "id" => "late", "kind" => "extra", "amount" => 100, "freq" => "monthly", "start" => 12.months.from_now.strftime("%Y-%m") }
    ])
    goal = stub(id: "goal")
    @analysis.stubs(:scenario_result).with(scenario, goal).returns(Scenario::Projection::Result.new(values: [], reach: 5, target: 1))

    assert_equal 5, @analysis.months_until_reach(scenario, goal)
    assert_equal 4, @analysis.reference_month(scenario, goal)
  end
end
