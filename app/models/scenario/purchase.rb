# When a scenario can buy a goal with a loan, and on what loan. Month by
# month it looks at the goal's savings under the scenario's other changes:
# the purchase is the first month, from the lever's earliest one, where the
# savings cover the minimum down payment and the household's monthly savings
# under the scenario can carry the repayment (one-off income the month after
# doesn't count, since the repayments go on). The loan is the rest of the
# target, so savings above the down payment borrow less.
#
# All amounts are in the family currency.
class Scenario::Purchase
  Plan = Data.define(:month, :savings, :loan, :payment, :down_payment)

  attr_reader :projection, :lever, :others

  # `others` are the scenario's other levers, with any earlier purchase
  # already turned into its loan. `savings_path` is the goal's balance per
  # month under them.
  def initialize(projection, lever, others, savings_path:)
    @projection = projection
    @lever = lever
    @others = others
    @savings_path = savings_path
  end

  # nil when nothing within the horizon works.
  def plan
    return @plan if defined?(@plan)

    @plan = find_plan
  end

  # The goal-funding loan the projections and cash flow use instead of the
  # purchase lever.
  def loan_lever
    return nil unless plan

    Scenario::Lever.from_h(
      "id" => lever.id,
      "kind" => "loan",
      "label" => lever.label || projection.goal.name,
      "goal_id" => lever.goal_id,
      "amount" => plan.loan,
      "rate" => lever.rate,
      "rate_period" => lever.rate_period,
      "term" => lever.term,
      "start" => Scenario::Lever.month_key(baseline.today.beginning_of_month + plan.month.months)
    )
  end

  def minimum_down_payment
    projection.target * lever.down_pct / 100
  end

  private
    def baseline
      projection.baseline
    end

    def find_plan
      (lever.start_offset(today: baseline.today)..Scenario::Projection::HORIZON_MONTHS).each do |month|
        savings = @savings_path[month].to_d
        next if savings < minimum_down_payment

        loan = [ projection.target - savings, 0 ].max.round(2)
        payment = lever.payment_for(loan)
        next if payment.positive? && payment > monthly_savings_after(month)

        return Plan.new(month: month, savings: savings, loan: loan, payment: payment, down_payment: [ savings, projection.target ].min)
      end

      nil
    end

    def monthly_savings_after(month)
      flows = Scenario::Cashflow.new(baseline, others, month + 1)
      [ flows.surplus, flows.regular_surplus ].min
    end
end
