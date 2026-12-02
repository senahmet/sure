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

  test "next color skips colors already in use" do
    assert_equal "#FF692E", Scenario.next_color_for(@family)
  end

  test "a blank name falls back to the automatic name" do
    scenario = scenarios(:raise)
    scenario.update!(name: "  ")

    assert_nil scenario.name
  end
end
