require "test_helper"

class ScenarioTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
  end

  test "rejects invalid levers and unknown colors" do
    scenario = @family.scenarios.new(color: "#2E90FA", levers: [ { "kind" => "cut", "pct" => 150 } ])
    assert_not scenario.valid?

    scenario.levers = []
    scenario.color = "#000000"
    assert_not scenario.valid?
  end

  test "assigns submitted fields only to levers already on the scenario" do
    scenario = scenarios(:freelance)
    scenario.assign_lever_params("lv1" => { "amount" => "900", "kind" => "loan" }, "nope" => { "amount" => "1" })

    assert_equal [ "lv1" ], scenario.lever_objects.map(&:id)
    assert_equal 900, scenario.lever_objects.first.amount
    assert_equal "extra", scenario.lever_objects.first.kind
  end

  test "merge combines levers into a new scenario with fresh ids" do
    merged = Scenario.merge([ scenarios(:freelance), scenarios(:raise) ], family: @family)

    assert_equal %w[extra salary], merged.lever_objects.map(&:kind)
    assert_empty merged.lever_objects.map(&:id) & %w[lv1 lv2]
    assert merged.save
  end

  test "a scenario holds at most one surplus override" do
    scenario = scenarios(:freelance)
    baseline = stub(monthly_income: 1_000.to_d, monthly_surplus: 300.to_d)

    scenario.add_lever("surplus", baseline: baseline)
    scenario.add_lever("surplus", baseline: baseline)
    assert_equal 1, scenario.lever_objects.count(&:surplus_override?)
    assert_not scenario.can_add_lever?("surplus")
    assert scenario.can_add_lever?("extra")

    scenario.levers = scenario.levers + [ { "id" => "dup", "kind" => "surplus", "amount" => 1, "start" => "2027-01" } ]
    assert_not scenario.valid?
  end

  test "merge keeps only the last surplus override" do
    first = @family.scenarios.new(levers: [ { "id" => "a", "kind" => "surplus", "amount" => 100, "start" => "2027-01" } ])
    second = @family.scenarios.new(levers: [ { "id" => "b", "kind" => "surplus", "amount" => 200, "start" => "2027-01" } ])
    merged = Scenario.merge([ first, scenarios(:freelance), second ], family: @family)

    assert_equal %w[extra surplus], merged.lever_objects.map(&:kind)
    assert_equal 200, merged.lever_objects.last.amount
    assert merged.valid?
  end

  test "merge keeps the last split between goals that was set" do
    split = { "mode" => "amount", "shares" => { goals(:vacation_italy).id => 300 } }
    first = @family.scenarios.new(levers: [], allocation: { "mode" => "percent", "shares" => { goals(:vacation_italy).id => 50 } })
    second = @family.scenarios.new(levers: [], allocation: split)

    assert_equal split, Scenario.merge([ first, second, scenarios(:freelance) ], family: @family).allocation
    assert_empty Scenario.merge([ scenarios(:freelance), scenarios(:raise) ], family: @family).allocation
  end

  test "rejects a split over 100 percent" do
    scenario = scenarios(:freelance)
    scenario.allocation = { "mode" => "percent", "shares" => { "a" => 70, "b" => 50 } }

    assert_not scenario.valid?
  end

  test "next color skips colors already in use" do
    assert_equal "#FF692E", Scenario.next_color_for(@family)
  end

  test "a blank name falls back to the automatic name" do
    scenario = scenarios(:raise)
    scenario.update!(name: "  ")

    assert_nil scenario.name
  end
end
