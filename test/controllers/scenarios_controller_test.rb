require "test_helper"

class ScenariosControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    @scenario = scenarios(:freelance)
    ensure_tailwind_build
  end

  test "redirects users without preview access" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => false))

    get scenarios_url

    assert_redirected_to root_path
    assert_match(/preview/i, flash[:alert])
  end

  test "index lists scenarios" do
    get scenarios_url

    assert_response :success
    assert_match "Ask for a raise", response.body
  end

  test "show renders every tab" do
    ScenariosController::TABS.each do |tab|
      get scenario_url(@scenario, tab: tab)
      assert_response :success
    end
  end

  test "flags a change whose account is gone on the detail page and builder" do
    @scenario.update!(levers: @scenario.levers + [ { "id" => "gone", "kind" => "sell", "account_id" => SecureRandom.uuid, "amount" => 1_000, "start" => 1.month.from_now.strftime("%Y-%m") } ])

    get scenario_url(@scenario)
    assert_response :success
    assert_match I18n.t("scenarios.show.changes.left_out"), response.body

    get edit_scenario_url(@scenario)
    assert_response :success
    assert_match I18n.t("scenarios.lever_fields.missing.sell"), response.body
  end

  test "create starts an empty scenario and opens the builder" do
    assert_difference -> { Scenario.count }, 1 do
      post scenarios_url
    end

    scenario = Scenario.order(:created_at).last
    assert_empty scenario.levers
    assert_redirected_to edit_scenario_url(scenario, goal_id: scenario_goal_id)
  end

  test "edit renders the builder" do
    get edit_scenario_url(@scenario)

    assert_response :success
  end

  test "update edits levers, adds and removes them" do
    patch scenario_url(@scenario), params: { scenario: { name: "Side gig", levers: { "lv1" => { amount: "750" } } }, add_lever: "return" }

    @scenario.reload
    assert_equal "Side gig", @scenario.name
    assert_equal [ 750, nil ], @scenario.lever_objects.map { |lever| lever.kind == "extra" ? lever.amount : nil }
    assert_equal %w[extra return], @scenario.lever_objects.map(&:kind)

    patch scenario_url(@scenario), params: { remove_lever: "lv1", done: "1" }

    assert_redirected_to scenario_url(@scenario, goal_id: scenario_goal_id)
    assert_equal %w[return], @scenario.reload.lever_objects.map(&:kind)
  end

  test "a loan can be tied to a goal in the builder" do
    goal_id = scenario_goal_id
    @scenario.update!(levers: @scenario.levers + [ { "id" => "home", "kind" => "loan", "amount" => 2_000, "rate" => 3, "rate_period" => "monthly", "term" => 120, "start" => 3.months.from_now.strftime("%Y-%m") } ])

    patch scenario_url(@scenario), params: { scenario: { levers: { "home" => { goal_id: goal_id } } } }

    assert_equal goal_id.to_s, @scenario.reload.lever_objects.last.goal_id
    get edit_scenario_url(@scenario)
    assert_response :success
    assert_select "select[name='scenario[levers][home][goal_id]'] option[selected][value='#{goal_id}']"
    assert_select "input[name='scenario[levers][home][down]']", count: 0
    get scenario_url(@scenario)
    assert_response :success
  end

  test "a purchase is added for the goal being looked at and shows its plan" do
    patch scenario_url(@scenario, goal_id: scenario_goal_id), params: { add_lever: "purchase" }

    lever = @scenario.reload.lever_objects.last
    assert_equal "purchase", lever.kind
    assert_equal scenario_goal_id.to_s, lever.goal_id

    get edit_scenario_url(@scenario, goal_id: scenario_goal_id)
    assert_response :success
    assert_select "input[name='scenario[levers][#{lever.id}][down_pct]']"
    assert_no_match(/translation missing/i, response.body)
    shows_plan = response.body.include?(I18n.t("scenarios.lever_fields.purchase.month"))
    assert shows_plan || response.body.include?("Not affordable within"), "the builder shows the purchase plan or why there is none"

    ScenariosController::TABS.each do |tab|
      get scenario_url(@scenario, tab: tab)
      assert_response :success
    end
    get scenarios_url
    assert_response :success
  end

  test "a surplus override shows the current savings and can only be added once" do
    patch scenario_url(@scenario), params: { add_lever: "surplus" }

    lever = @scenario.reload.lever_objects.last
    assert_equal "surplus", lever.kind

    patch scenario_url(@scenario), params: { scenario: { levers: { lever.id => { amount: "-250" } } }, add_lever: "surplus" }

    assert_redirected_to edit_scenario_url(@scenario, goal_id: scenario_goal_id)
    @scenario.reload
    assert_equal 1, @scenario.lever_objects.count(&:surplus_override?)
    assert_equal(-250, @scenario.lever_objects.last.amount)

    get edit_scenario_url(@scenario)
    assert_response :success
    assert_no_match(/translation missing/i, response.body)
    assert_select "input[name='scenario[levers][#{lever.id}][amount]']:not([min])"
    assert_select "button[name='add_lever'][value='surplus'][disabled]"
    assert_includes response.body, I18n.t("scenarios.lever_fields.surplus.current")
    get scenario_url(@scenario)
    assert_response :success
  end

  test "the builder splits savings between goals by percentage or amount" do
    home, trip = goals(:vacation_italy), goals(:emergency_fund)
    [ home, trip ].each { |goal| goal.update!(target_amount: 9_000_000) }
    patch scenario_url(@scenario), params: { scenario: { levers: { "lv1" => { amount: "500" } } }, add_lever: "surplus" }
    override = @scenario.reload.lever_objects.last
    patch scenario_url(@scenario), params: { scenario: { levers: { "lv1" => { amount: "0" }, override.id => { amount: "80000" } } } }
    assert_empty @scenario.reload.allocation

    patch scenario_url(@scenario), params: { scenario: { allocation: { mode: "percent", shares: { home.id => "75", trip.id => "25" } } } }
    assert_equal({ "mode" => "percent", "shares" => { home.id => 75, trip.id => 25 } }, @scenario.reload.allocation.then { |split| split.merge("shares" => split["shares"].slice(home.id, trip.id)) })

    patch scenario_url(@scenario), params: { scenario: { allocation: { mode: "amount", shares: { home.id => "75", trip.id => "25" } } } }
    assert_equal [ 60_000, 20_000 ], @scenario.reload.allocation["shares"].values_at(home.id, trip.id)

    get edit_scenario_url(@scenario)
    assert_response :success
    assert_no_match(/translation missing/i, response.body)
    assert_select "input[name='scenario[allocation][shares][#{home.id}]'][value='60000']"
    get scenario_url(@scenario)
    assert_response :success
    assert_no_match(/translation missing/i, response.body)
    assert_includes response.body, "60,000"
    assert_includes response.body, "20,000"

    # A goal already reached leaves its part to the other.
    home.update!(target_amount: 1)
    get scenario_url(@scenario)
    assert_includes response.body, "80,000"
  end

  test "a split over 100 percent is not saved" do
    patch scenario_url(@scenario), params: { scenario: { allocation: { mode: "percent", shares: { goals(:vacation_italy).id => "80", goals(:emergency_fund).id => "50" } } } }

    assert_response :unprocessable_entity
    assert_includes response.body, "The shares add up to 130%"
    assert_empty @scenario.reload.allocation
  end

  test "a one-off can be sent to one goal" do
    @scenario.update!(levers: [ { "id" => "bonus", "kind" => "extra", "amount" => 900, "freq" => "once", "start" => 1.month.from_now.strftime("%Y-%m") } ])
    goal_id = goals(:emergency_fund).id

    patch scenario_url(@scenario), params: { scenario: { levers: { "bonus" => { into_goal_id: goal_id } } } }

    assert_equal goal_id, @scenario.reload.lever_objects.sole.into_goal_id
    get edit_scenario_url(@scenario)
    assert_select "select[name='scenario[levers][bonus][into_goal_id]'] option[selected][value='#{goal_id}']"
  end

  test "warns when a change makes spending outrun income" do
    @scenario.update!(levers: [ { "id" => "big", "kind" => "expense", "amount" => 9_000_000, "freq" => "once", "start" => 1.month.from_now.strftime("%Y-%m") } ])

    get scenario_url(@scenario)
    assert_response :success
    assert_match(/savings can.{1,6}t cover the difference/, response.body)
  end

  test "update re-renders the builder for an invalid lever" do
    patch scenario_url(@scenario), params: { scenario: { levers: { "lv1" => { amount: "-5" } } } }

    assert_response :unprocessable_entity
    assert_equal 500, @scenario.reload.lever_objects.first.amount
  end

  test "rename opens a dialog and saves the name without the builder" do
    get rename_scenario_url(@scenario)
    assert_response :success

    patch scenario_url(@scenario, goal_id: scenario_goal_id), params: { done: "1", scenario: { name: "Side gig" } }

    assert_redirected_to scenario_url(@scenario, goal_id: scenario_goal_id)
    assert_equal "Side gig", @scenario.reload.name
  end

  test "the detail page keeps edit, rename and delete in its menu" do
    get scenario_url(@scenario)

    assert_select "[data-testid='scenario-menu']" do
      assert_select "a[href^='#{edit_scenario_path(@scenario)}']"
      assert_select "a[href^='#{rename_scenario_path(@scenario)}']"
      assert_select "form[action^='#{scenario_path(@scenario)}'] input[name='_method'][value='delete']"
    end
  end

  test "destroy removes the scenario" do
    assert_difference -> { Scenario.count }, -1 do
      delete scenario_url(@scenario)
    end
  end

  test "compare needs two scenarios" do
    get compare_scenarios_url(ids: [ @scenario.id ])
    assert_redirected_to scenarios_url(goal_id: scenario_goal_id)

    get compare_scenarios_url(ids: [ @scenario.id, scenarios(:raise).id ])
    assert_response :success
  end

  test "merge creates a combined scenario" do
    assert_difference -> { Scenario.count }, 1 do
      post merge_scenarios_url(ids: [ @scenario.id, scenarios(:raise).id ])
    end

    assert_equal %w[extra salary], Scenario.order(:created_at).last.lever_objects.map(&:kind)
  end

  test "scenarios of another family are not found" do
    other = Scenario.create!(family: families(:empty), color: Scenario::COLORS.first, levers: [])

    get scenario_url(other)

    assert_redirected_to scenarios_url
  end

  private
    def scenario_goal_id
      Scenario::Analysis.new(@user.family, user: @user).goal&.id
    end
end
