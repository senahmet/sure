require "application_system_test_case"

# The scenario flows that need a browser: select mode on the grid, the
# goal menu, the builder's submit buttons, and chart labels once laid out.
# The numbers behind them are covered by the model tests.
class ScenariosTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    # Scenarios sit behind the preview gate.
    @user.update!(
      preferences: (@user.preferences || {}).merge("preview_features_enabled" => true),
      show_ai_sidebar: false
    )
    sign_in @user
  end

  test "builds a scenario from the goals card and reads it on every tab" do
    visit plan_path
    click_on I18n.t("plans.goals_card.scenarios")
    assert_selector "h1", text: I18n.t("scenarios.index.title")

    assert_difference -> { Scenario.count }, 1 do
      click_on I18n.t("scenarios.index.scenarios.new")
      assert_selector "h1", text: I18n.t("scenarios.edit.title")
    end

    click_on I18n.t("scenarios.levers.kinds.extra.title")
    assert_selector "h3", text: I18n.t("scenarios.levers.kinds.extra.title")
    assert_equal [ "extra" ], Scenario.order(:created_at).last.lever_objects.map(&:kind)

    click_on I18n.t("scenarios.edit.done")
    assert_selector "[data-controller='scenario-projection-chart'] svg"

    ScenariosController::TABS.each do |tab|
      click_on I18n.t("scenarios.show.tabs.#{tab}")
      assert_current_path(/tab=#{tab}/)
    end
  end

  test "selecting two scenarios enables compare, and compare can merge them" do
    visit scenarios_path
    click_on I18n.t("scenarios.index.select.start")
    assert_button I18n.t("scenarios.index.select.compare"), disabled: true

    all("[data-scenario-selection-id-param]").first(2).each(&:click)
    assert_text I18n.t("scenarios.index.select.count_template").sub("%{count}", "2")
    click_on I18n.t("scenarios.index.select.compare")

    assert_selector "h1", text: I18n.t("scenarios.compare.title")
    assert_selector "th", text: /ask for a raise/i

    assert_difference -> { Scenario.count }, 1 do
      click_on I18n.t("scenarios.compare.merge")
      assert_text I18n.t("scenarios.merge.merged", count: 2)
    end
  end

  test "the detail menu renames a scenario in place" do
    scenario = scenarios(:freelance)
    visit scenario_path(scenario)

    within("[data-testid='scenario-menu']") do
      find("button[aria-haspopup='menu']").click
      click_on I18n.t("scenarios.header.rename")
    end
    within("dialog") do
      fill_in I18n.t("scenarios.edit.name"), with: "Weekend gigs"
      click_on I18n.t("scenarios.rename.save")
    end

    assert_selector "h1", text: "Weekend gigs"
    assert_current_path(/\/scenarios\/#{scenario.id}/)
    assert_equal "Weekend gigs", scenario.reload.name
  end

  test "the goal menu switches which goal the page projects" do
    goal = goals(:emergency_fund)
    visit scenarios_path

    find("button[aria-label^='#{I18n.t("scenarios.header.goal_picker", goal: "")}']").click
    within("[role='menu']") { click_on goal.name }

    assert_current_path(/goal_id=#{goal.id}/)
    assert_selector "button[aria-label='#{I18n.t("scenarios.header.goal_picker", goal: goal.name)}']"
  end

  test "splitting savings between goals recovers from a total over 100 percent" do
    home, trip = goals(:vacation_italy), goals(:emergency_fund)
    scenario = scenarios(:freelance)
    visit edit_scenario_path(scenario)

    share = ->(goal) { find("input[name='scenario[allocation][shares][#{goal.id}]']") }
    share.call(home).set("70").send_keys(:tab)
    assert_text "The shares add up to"
    assert_equal "70", share.call(home).value
    share.call(trip).set("30").send_keys(:tab)
    assert_no_text "The shares add up to"
    assert_equal [ 70, 30 ], scenario.reload.allocation["shares"].values_at(home.id, trip.id)

    select I18n.t("scenarios.allocation.modes.amount", currency: "$"), from: I18n.t("scenarios.allocation.mode")
    assert_text I18n.t("scenarios.allocation.hint.amount").first(40)
    assert_equal "amount", scenario.reload.allocation["mode"]
  end

  test "projection axis labels do not overlap on a phone" do
    page.current_window.resize_to(390, 844)
    visit scenario_path(scenarios(:freelance))
    assert_selector "[data-controller='scenario-projection-chart'] svg text"

    boxes = page.evaluate_script(<<~JS)
      (() => {
        const texts = Array.from(document.querySelectorAll("[data-controller='scenario-projection-chart'] svg text"));
        const bottom = Math.max(...texts.map((t) => Number(t.getAttribute("y")) || 0));
        return texts
          .filter((t) => Number(t.getAttribute("y")) === bottom)
          .map((t) => { const r = t.getBoundingClientRect(); return [r.left, r.right]; })
          .sort((a, b) => a[0] - b[0]);
      })()
    JS

    assert_operator boxes.size, :>=, 2, "premise: the x axis has labels"
    boxes.each_cons(2) do |(_, right), (left, _)|
      assert_operator right, :<=, left, "x-axis labels overlap: #{boxes.inspect}"
    end
  end
end
