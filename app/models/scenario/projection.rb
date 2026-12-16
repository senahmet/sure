# Month-by-month balance of one goal over the scenario horizon, with and
# without a set of levers.
#
# The baseline path is the goal's own pace (its recent monthly inflow) plus
# growth at the baseline annual return. A scenario adds the change it makes
# to the household's monthly surplus, on the assumption that the difference
# goes to (or comes out of) this goal, and can override the return rate.
# A loan taken out for this goal counts toward it in full in the month it is
# drawn, so the goal is reached once savings plus the loan cover the target.
# Amounts are in the family currency.
class Scenario::Projection
  HORIZON_MONTHS = 180

  Result = Data.define(:values, :reach, :target)

  attr_reader :baseline, :goal

  def initialize(baseline, goal)
    @baseline = baseline
    @goal = goal
  end

  def self.eligible_goals(goals)
    goals.select { |goal| goal.target_amount.to_d.positive? }
  end

  def target
    @target ||= to_family_currency(goal.target_amount_money)
  end

  def current
    @current ||= to_family_currency(goal.progress_amount_money)
  end

  def monthly_pace
    @monthly_pace ||= goal.pace_measurable? ? to_family_currency(goal.pace_money) : 0.to_d
  end

  def baseline_result
    @baseline_result ||= run([])
  end

  def run(levers)
    balance = current
    values = []
    reach = nil

    (0..HORIZON_MONTHS).each do |month|
      balance += goal_loans(levers, month)
      values << balance.round(2)
      reach ||= month if balance >= target - 0.5

      rate = rate_at(levers, month) / 100
      balance = balance * (1 + rate / 12) + monthly_pace + surplus_change(levers, month)
    end

    Result.new(values: values, reach: reach, target: target)
  end

  private
    def surplus_change(levers, month)
      return 0 if levers.empty?

      Scenario::Cashflow.new(baseline, levers, month, goal: goal).surplus - baseline.monthly_surplus
    end

    def goal_loans(levers, month)
      levers.select { |lever| lever.funds_goal?(goal) }
            .sum { |lever| lever.loan_at(month, today: baseline.today)[:proceeds] }
    end

    # The latest active return lever wins over the baseline assumption.
    def rate_at(levers, month)
      lever = levers.reverse.find { |candidate| candidate.kind == "return" && candidate.active?(month, today: baseline.today) }
      lever ? lever.rate : baseline.annual_return
    end

    def to_family_currency(money)
      goal.convert_money(money, to: baseline.currency).amount.to_d
    end
end
