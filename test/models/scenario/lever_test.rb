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

  test "loan payment amortizes the principal" do
    lever = Scenario::Lever.from_h("kind" => "loan", "amount" => 12_000, "rate" => 12, "term" => 12, "down" => 1_000, "start" => "2027-01")

    assert_in_delta 1066.19, lever.loan_payment, 0.01
    assert_equal({ down: 1_000, payment: lever.loan_payment }, lever.loan_at(1, today: @today))
    assert_equal 0, lever.loan_at(13, today: @today)[:payment]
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
end
