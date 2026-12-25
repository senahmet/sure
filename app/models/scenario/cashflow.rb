# A month of household cash flow with a scenario's levers applied on top of
# the baseline averages. Income and spending are split into named lines so
# the cashflow chart and the "where money goes" Sankey can show which parts a
# scenario added.
class Scenario::Cashflow
  # `one_off` money isn't part of the recurring savings: a sale, a one-time
  # or yearly amount, a loan's payout. `goal_id` is the goal it all goes to.
  Line = Data.define(:name, :amount, :scenario, :one_off, :goal_id) do
    def initialize(name:, amount:, scenario:, one_off: false, goal_id: nil)
      super
    end
  end

  attr_reader :baseline, :levers, :month, :unbought_goal_ids

  # Repayments of a loan that buys one of `unbought_goal_ids` are left out,
  # since they only start once the goal has been bought. The projections pass
  # the goals they haven't reached yet.
  def initialize(baseline, levers, month, unbought_goal_ids: [])
    @baseline = baseline
    @levers = levers
    @month = month
    @unbought_goal_ids = unbought_goal_ids
  end

  # Baseline income lines scaled by any salary change and pause. A raise is
  # its own line so the Sankey can colour it as the scenario's.
  def income_lines
    @income_lines ||= begin
      lines = baseline.income_categories.map do |flow|
        Line.new(name: flow.name, amount: flow.monthly * [ salary_factor, 1 ].min * keep, scenario: false)
      end
      lines << Line.new(name: I18n.t("scenarios.cashflow.raise"), amount: raise_amount, scenario: true) if raise_amount.positive?
      lines + extra_lines + surplus_override_lines(:income)
    end
  end

  def expense_lines
    @expense_lines ||= begin
      lines = baseline.expense_categories.map do |flow|
        Line.new(name: flow.name, amount: flow.monthly * (1 - cut_for(flow.key) / 100), scenario: false)
      end
      lines + new_expense_lines + surplus_override_lines(:expense)
    end
  end

  def baseline_income
    income_lines.reject(&:scenario).sum(&:amount)
  end

  def income
    income_lines.sum(&:amount)
  end

  def expenses
    expense_lines.sum(&:amount)
  end

  def surplus
    income - expenses
  end

  # Savings from money that comes in and goes out every month.
  def regular_surplus
    surplus - one_off_surplus
  end

  def one_off_surplus
    income_lines.select(&:one_off).sum(0.to_d, &:amount) - expense_lines.select(&:one_off).sum(0.to_d, &:amount)
  end

  # One-off income meant for a single goal, by goal id.
  def earmarked
    income_lines.select(&:goal_id).group_by(&:goal_id).transform_values { |lines| lines.sum(0.to_d, &:amount) }
  end

  private
    def active
      @active ||= levers.select { |lever| lever.active?(month, today: baseline.today) }
    end

    def salary_factor
      @salary_factor ||= active.select { |lever| lever.kind == "salary" }
                               .reduce(1.to_d) { |factor, lever| factor * (1 + lever.pct / 100) }
    end

    # Share of baseline income still paid; the deepest active pause wins.
    def keep
      @keep ||= 1 - (active.select { |lever| lever.kind == "pause" }.map(&:pct).max || 0).clamp(0, 100) / 100
    end

    def raise_amount
      @raise_amount ||= salary_factor > 1 ? baseline.monthly_income * (salary_factor - 1) * keep : 0
    end

    # The active surplus override (the last one, should there be several):
    # the gap between its amount and the baseline's savings becomes one
    # adjustment line, income when it raises savings, spending when it lowers
    # them, so the other levers still stack on top.
    def surplus_adjustment
      @surplus_adjustment ||= begin
        override = active.reverse.find(&:surplus_override?)
        override ? override.amount - baseline.monthly_surplus : 0.to_d
      end
    end

    def surplus_override_lines(side)
      adjustment = side == :income ? surplus_adjustment : -surplus_adjustment
      return [] unless adjustment.positive?

      [ Line.new(name: I18n.t("scenarios.cashflow.surplus_adjustment"), amount: adjustment, scenario: true) ]
    end

    def cut_for(category_key)
      active.select { |lever| lever.kind == "cut" && lever.category_id.to_s == category_key.to_s }
            .sum(&:pct).clamp(0, 100).to_d
    end

    def extra_lines
      levers.filter_map do |lever|
        amount = case lever.kind
        when "extra" then lever.amount_at(month, today: baseline.today)
        when "earner" then lever.active?(month, today: baseline.today) ? lever.amount : 0
        when "sell" then lever.amount_at(month, today: baseline.today)
        when "loan" then lever.funds_goal? ? 0 : lever.loan_at(month, today: baseline.today)[:proceeds]
        else 0
        end
        next unless amount.positive?

        Line.new(name: income_name(lever), amount: amount, scenario: true, one_off: lever.irregular?, goal_id: lever.into_goal_id)
      end
    end

    def new_expense_lines
      levers.each_with_object([]) do |lever, lines|
        case lever.kind
        when "expense"
          amount = lever.amount_at(month, today: baseline.today)
          lines << Line.new(name: lever.label || I18n.t("scenarios.levers.kinds.expense.title"), amount: amount, scenario: true, one_off: lever.irregular?) if amount.positive?
        when "loan"
          loan = lever.loan_at(month, today: baseline.today)
          loan_name = lever.label || I18n.t("scenarios.levers.defaults.loan_label")
          lines << Line.new(name: I18n.t("scenarios.cashflow.down_payment", name: loan_name), amount: loan[:down], scenario: true, one_off: true) if loan[:down].positive? && !lever.funds_goal?
          lines << Line.new(name: I18n.t("scenarios.cashflow.loan_payment", name: loan_name), amount: loan[:payment], scenario: true) if loan[:payment].positive? && !(lever.funds_goal? && unbought_goal_ids.include?(lever.goal_id))
        end
      end
    end

    def income_name(lever)
      case lever.kind
      when "extra" then lever.label || I18n.t("scenarios.levers.kinds.extra.title")
      when "earner" then lever.name || I18n.t("scenarios.levers.kinds.earner.title")
      when "sell" then I18n.t("scenarios.cashflow.sale", name: baseline.asset(lever.account_id)&.name || I18n.t("scenarios.cashflow.asset"))
      when "loan" then I18n.t("scenarios.cashflow.loan_proceeds", name: lever.label || I18n.t("scenarios.levers.defaults.loan_label"))
      end
    end
end
