require "test_helper"

class Scenario::AllocationTest < ActiveSupport::TestCase
  Goal = Struct.new(:id, :saving, :reached) do
    def saving? = saving && !reached
    def reached? = reached
  end

  setup do
    @home = Goal.new("home", true, false)
    @car = Goal.new("car", true, false)
    @goals = [ @home, @car ]
  end

  test "splits equally between goals being saved for by default" do
    paused = Goal.new("paused", false, false)

    assert_equal({ "home" => 50, "car" => 50, "paused" => 0 }, default.shares(@goals + [ paused ]))
    assert_equal({ "home" => 100 }, default.shares([ @home ]))
    assert_empty default.to_h
  end

  test "percentages leave the rest unassigned" do
    allocation = percent("home" => 70, "car" => 20)

    assert_equal({ "home" => 56_000, "car" => 16_000 }, allocation.monthly(@goals, 80_000))
    assert_equal 72_000, allocation.assigned(@goals, regular: 80_000)
  end

  test "amounts come out of the savings and shrink together when there isn't enough" do
    allocation = amount("home" => 60_000, "car" => 20_000)

    assert_equal({ "home" => 60_000, "car" => 20_000 }, allocation.monthly(@goals, 80_000))
    assert_equal({ "home" => 60_000, "car" => 20_000 }, allocation.monthly(@goals, 90_000))
    assert_equal({ "home" => 30_000, "car" => 10_000 }, allocation.monthly(@goals, 40_000))
  end

  test "one-off money is split in proportion to fixed amounts" do
    allocation = amount("home" => 60_000, "car" => 20_000)

    assert_equal 280_000, allocation.assigned(@goals, regular: 80_000, one_off: 200_000)
  end

  test "a goal without a share takes over once the others are done" do
    allocation = percent("home" => 0, "car" => 100)

    assert_equal({ "home" => 0, "car" => 80 }, allocation.split(80, @goals))
    assert_equal({ "home" => 80 }, allocation.split(80, @goals, open: [ @home ]))
  end

  test "the share of a goal that is gone moves to the others" do
    assert_equal({ "home" => 100 }, percent("home" => 60, "car" => 40).shares([ @home ]))
    assert_equal({ "home" => 100 }, percent("home" => 0, "car" => 100).shares([ @home ]))
  end

  test "switching the mode keeps the split" do
    allocation = percent("home" => 75, "car" => 25)
    form = { "mode" => "amount", "shares" => { "home" => "75", "car" => "25" } }
    amounts = allocation.assign(form, @goals, regular: 80_000)

    assert_equal({ "mode" => "amount", "shares" => { "home" => 60_000, "car" => 20_000 } }, amounts.to_h)

    back = amounts.assign({ "mode" => "percent", "shares" => { "home" => "60000", "car" => "20000" } }, @goals, regular: 80_000)
    assert_equal({ "mode" => "percent", "shares" => { "home" => 75, "car" => 25 } }, back.to_h)
  end

  test "submitting the equal default keeps it a default, whatever the goal count" do
    goals = @goals + [ Goal.new("trip", true, false) ]
    form = { "mode" => "percent", "shares" => { "home" => "33.33", "car" => "33.33", "trip" => "33.33" } }

    assert_empty default.assign(form, goals, regular: 80_000).to_h
  end

  test "ignores goals that aren't the family's and unreadable numbers" do
    form = { "mode" => "nope", "shares" => { "home" => "abc", "car" => "40", "other" => "60" } }

    assert_equal({ "mode" => "percent", "shares" => { "home" => 0, "car" => 40 } }, default.assign(form, @goals, regular: 100).to_h)
  end

  test "rejects percentages over 100 and negative shares" do
    assert_equal [ :over_100 ], percent("home" => 70, "car" => 50).errors
    assert_equal [ :negative ], amount("home" => -1).errors
    assert percent("home" => 66.67, "car" => 33.34).valid?
    assert amount("home" => 500, "car" => 500).valid?
  end

  private
    def default = Scenario::Allocation.new
    def percent(shares) = Scenario::Allocation.new(mode: "percent", shares: shares)
    def amount(shares) = Scenario::Allocation.new(mode: "amount", shares: shares)
end
