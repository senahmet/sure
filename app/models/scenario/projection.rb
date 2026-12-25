# One goal as the scenario projections see it: what is saved, what it needs,
# and whether monthly savings should go to it. Amounts are in the family
# currency. Scenario::Simulation works out the month-by-month balances.
class Scenario::Projection
  HORIZON_MONTHS = 180
  # Rounding slack when checking a balance against the target.
  REACH_TOLERANCE = 0.5.to_d

  Result = Data.define(:values, :reach, :target)

  attr_reader :baseline, :goal

  def initialize(baseline, goal)
    @baseline = baseline
    @goal = goal
  end

  def self.eligible_goals(goals)
    goals.select { |goal| goal.target_amount.to_d.positive? }
  end

  def id
    goal.id.to_s
  end

  def target
    @target ||= to_family_currency(goal.target_amount_money)
  end

  def current
    @current ||= to_family_currency(goal.progress_amount_money)
  end

  def reached?(balance = current)
    balance >= target - REACH_TOLERANCE
  end

  # Whether the goal gets an equal share by default: a paused goal or one
  # already reached doesn't.
  def saving?
    !goal.paused? && !reached?
  end

  private
    def to_family_currency(money)
      goal.convert_money(money, to: baseline.currency).amount.to_d
    end
end
