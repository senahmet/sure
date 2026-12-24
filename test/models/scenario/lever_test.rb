require "test_helper"

class Scenario::LeverTest < ActiveSupport::TestCase
  setup do
    @today = Date.new(2026, 12, 15)
  end

  test "keeps only the fields of its kind and coerces numbers" do
    lever = Scenario::Lever.from_h("id" => "a", "kind" => "salary", "pct" => "12.5", "amount" => "999", "start" => "2027-03")

    assert_equal({ "id" => "a", "kind" => "salary", "pct" => 12.5, "start" => "2027-03" }, lever.to_h)
  end

  test "month offsets count from the current month" do
    assert_equal 0, Scenario::Lever.month_offset("2026-12", today: @today)
    assert_equal 3, Scenario::Lever.month_offset("2027-03", today: @today)
    assert_nil Scenario::Lever.month_offset("2027-13", today: @today)
  end

  test "a recurring lever is active between its start and end months" do
    lever = Scenario::Lever.from_h("kind" => "earner", "amount" => 100, "start" => "2027-01", "end" => "2027-03")

    assert_equal [ 0, 100, 100, 100, 0 ], (0..4).map { |month| lever.amount_at(month, today: @today) }
  end

  test "a one-off lever pays only in its start month" do
    lever = Scenario::Lever.from_h("kind" => "extra", "amount" => 100, "freq" => "once", "start" => "2027-02")

    assert lever.once?
    assert_equal [ 0, 0, 100, 0 ], (0..3).map { |month| lever.amount_at(month, today: @today) }
  end

  test "a weekly lever adds its monthly equivalent" do
    lever = Scenario::Lever.from_h("kind" => "extra", "amount" => 120, "freq" => "weekly", "start" => "2027-01")

    assert_equal [ 0, 520, 520 ], (0..2).map { |month| lever.amount_at(month, today: @today) }
  end

  test "a yearly lever pays in its start month and every twelve months after" do
    lever = Scenario::Lever.from_h("kind" => "extra", "amount" => 1_000, "freq" => "yearly", "start" => "2027-01", "end" => "2028-06")

    paid = (0..30).select { |month| lever.amount_at(month, today: @today).positive? }
    assert_equal [ 1, 13 ], paid
  end

  test "a loan pays out in its start month and is repaid from the next" do
    lever = Scenario::Lever.from_h("kind" => "loan", "amount" => 12_000, "rate" => 12, "rate_period" => "yearly", "term" => 12, "down" => 1_000, "start" => "2027-01")

    assert_in_delta 1066.19, lever.loan_payment, 0.01
    assert_equal({ proceeds: 12_000, down: 1_000, payment: 0 }, lever.loan_at(1, today: @today))
    assert_equal({ proceeds: 0, down: 0, payment: lever.loan_payment }, lever.loan_at(2, today: @today))
    assert_equal lever.loan_payment, lever.loan_at(13, today: @today)[:payment]
    assert_equal 0, lever.loan_at(14, today: @today)[:payment]
    assert_equal 13, lever.loan_payoff_offset(today: @today)
    assert_equal 2, lever.effect_offset(today: @today)
  end

  test "a monthly loan rate is used as is" do
    lever = Scenario::Lever.from_h("kind" => "loan", "amount" => 2_000_000, "rate" => 3.95, "rate_period" => "monthly", "term" => 180)

    assert_in_delta 79_075, lever.loan_payment, 5
    assert lever.valid?
    assert_includes Scenario::Lever.from_h("kind" => "loan", "amount" => 1, "rate" => 25, "rate_period" => "monthly", "term" => 12).errors, :rate
  end

  test "a loan saved without a rate period keeps its yearly rate" do
    assert_equal "yearly", Scenario::Lever.from_h("kind" => "loan", "rate" => 12).rate_period
  end

  test "an interest-free loan splits the principal evenly" do
    lever = Scenario::Lever.from_h("kind" => "loan", "amount" => 1_200, "rate" => 0, "term" => 12)

    assert_equal 100, lever.loan_payment
  end

  test "validates ranges and dates" do
    assert Scenario::Lever.from_h("kind" => "cut", "pct" => 20, "start" => "2027-01").valid?
    assert_includes Scenario::Lever.from_h("kind" => "cut", "pct" => 120).errors, :pct
    assert_includes Scenario::Lever.from_h("kind" => "pause", "pct" => 100, "start" => "2027-01").errors, :pause_end
    assert_includes Scenario::Lever.from_h("kind" => "extra", "amount" => 1, "start" => "2027-05", "end" => "2027-01").errors, :end
    assert_includes Scenario::Lever.from_h("kind" => "bogus").errors, :kind
  end

  test "build sizes defaults from the baseline" do
    baseline = OpenStruct.new(monthly_income: 48_213, expense_categories: [], asset_accounts: [])
    lever = Scenario::Lever.build("extra", baseline: baseline, today: @today)

    assert_equal 4_800, lever.amount
    assert_equal "2027-01", lever.start
    assert lever.valid?
  end

  test "a sale or cut whose account or category is gone is a missing reference" do
    baseline = stub(asset: nil, expense_category: nil)
    baseline.stubs(:asset).with("acct").returns(Scenario::Baseline::Asset.new(id: "acct", name: "Car", amount: 1))
    baseline.stubs(:expense_category).with("food").returns(:food)

    assert_not Scenario::Lever.from_h("kind" => "sell", "account_id" => "acct").missing_reference?(baseline)
    assert Scenario::Lever.from_h("kind" => "sell", "account_id" => "gone").missing_reference?(baseline)
    assert_not Scenario::Lever.from_h("kind" => "cut", "category_id" => "food").missing_reference?(baseline)
    assert Scenario::Lever.from_h("kind" => "cut", "category_id" => "gone").missing_reference?(baseline)
    assert_not Scenario::Lever.from_h("kind" => "extra", "amount" => 1).missing_reference?(baseline)
  end

  test "a loan for a goal that is gone is a missing reference" do
    baseline = stub
    baseline.stubs(:goal).with("home").returns(:home)
    baseline.stubs(:goal).with("gone").returns(nil)

    assert_not Scenario::Lever.from_h("kind" => "loan", "goal_id" => "home").missing_reference?(baseline)
    assert Scenario::Lever.from_h("kind" => "loan", "goal_id" => "gone").missing_reference?(baseline)
    assert_not Scenario::Lever.from_h("kind" => "loan", "goal_id" => "").missing_reference?(baseline)
    assert Scenario::Lever.from_h("kind" => "loan", "goal_id" => "home").funds_goal?
    assert_not Scenario::Lever.from_h("kind" => "loan").funds_goal?
  end

  test "a surplus override may be negative but other amounts may not" do
    assert Scenario::Lever.from_h("kind" => "surplus", "amount" => -500, "start" => "2027-01").valid?
    assert_not Scenario::Lever.from_h("kind" => "extra", "amount" => -500, "freq" => "monthly", "start" => "2027-01").valid?
    assert_not Scenario::Lever.from_h("kind" => "surplus", "amount" => 1, "start" => "2027-03", "end" => "2027-01").valid?
  end

  test "a new surplus override starts this month at the baseline savings" do
    baseline = stub(monthly_income: 1_000.to_d, monthly_surplus: 612.4.to_d)
    lever = Scenario::Lever.build("surplus", baseline: baseline, today: @today)

    assert_equal 612, lever.amount
    assert_equal "2026-12", lever.start
    assert lever.surplus_override?
  end
end
