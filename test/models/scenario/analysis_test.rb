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
end
