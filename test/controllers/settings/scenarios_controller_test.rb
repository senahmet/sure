require "test_helper"

class Settings::ScenariosControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    ensure_tailwind_build
  end

  test "redirects users without preview access" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => false))

    get settings_scenarios_url

    assert_redirected_to root_path
  end

  test "shows the settings" do
    get settings_scenarios_url

    assert_response :success
  end

  test "an admin updates the family's assumptions" do
    patch settings_scenarios_url, params: { family: { scenario_cashflow_window_months: 6, scenario_baseline_annual_return: "7.5" } }

    assert_redirected_to settings_scenarios_url
    family = @user.family.reload
    assert_equal 6, family.scenario_cashflow_window_months
    assert_equal 7.5, family.scenario_baseline_annual_return
  end

  test "an admin picks the savings categories, limited to the family's own top-level ones" do
    family = @user.family
    foreign = families(:empty).categories.create!(name: "Foreign savings", color: "#10A861", lucide_icon: "piggy-bank")

    patch settings_scenarios_url, params: { family: { scenario_savings_category_ids: [ "", categories(:food_and_drink).id, categories(:subcategory).id, foreign.id ] } }

    assert_redirected_to settings_scenarios_url
    assert_equal [ categories(:food_and_drink).id ], family.reload.scenario_savings_category_ids

    patch settings_scenarios_url, params: { family: { scenario_savings_category_ids: [ "" ] } }

    assert_equal [], family.reload.scenario_savings_category_ids
  end

  test "rejects an unsupported window" do
    patch settings_scenarios_url, params: { family: { scenario_cashflow_window_months: 5 } }

    assert_equal 12, @user.family.reload.scenario_cashflow_window_months
  end

  test "members cannot change them" do
    member = users(:family_member)
    member.update!(preferences: (member.preferences || {}).merge("preview_features_enabled" => true))
    sign_in member

    patch settings_scenarios_url, params: { family: { scenario_cashflow_window_months: 3 } }

    assert_equal 12, member.family.reload.scenario_cashflow_window_months
  end
end
