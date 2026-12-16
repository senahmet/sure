# The family's "nothing changes" picture that every scenario is measured
# against: average monthly income and spending by top-level category over the
# family's chosen window of full months, the baseline investment return, and
# the assets a "sell an asset" change can pick from. All amounts are in the
# family currency.
#
# Money put into savings is not spending: categories the family marks as
# savings (plus investment contributions, which are transfers into its own
# investment accounts) are left out of the expense lines, so the surplus is
# what the household saves each month, whether as cash left over or as a
# purchase like gold.
class Scenario::Baseline
  CategoryFlow = Data.define(:key, :name, :color, :monthly)
  Asset = Data.define(:id, :name, :amount)

  WINDOWS = [ 3, 6, 12 ].freeze

  attr_reader :family, :user, :today

  def initialize(family, user:, today: Date.current)
    @family = family
    @user = user
    @today = today
  end

  def currency
    family.currency
  end

  def window_months
    family.scenario_cashflow_window_months
  end

  def annual_return
    family.scenario_baseline_annual_return.to_d
  end

  # Full calendar months only: the current month is still in progress.
  def period
    @period ||= Period.custom(
      start_date: today.beginning_of_month - window_months.months,
      end_date: today.beginning_of_month - 1.day
    )
  end

  def expense_categories
    @expense_categories ||= spending_flows.reject { |flow| savings_key?(flow.key) }
  end

  # Spending in the savings categories, which counts toward the surplus.
  def savings_categories
    @savings_categories ||= spending_flows.select { |flow| savings_key?(flow.key) }
  end

  # Money coming back out of a savings category (selling gold, say) is
  # savings drawn down, not income.
  def income_categories
    @income_categories ||= category_flows(:income).reject { |flow| savings_key?(flow.key) }
  end

  def monthly_income
    @monthly_income ||= income_categories.sum(&:monthly)
  end

  def monthly_expenses
    @monthly_expenses ||= expense_categories.sum(&:monthly)
  end

  # Average monthly savings: income minus everything that isn't saving.
  def monthly_surplus
    monthly_income - monthly_expenses
  end

  def monthly_set_aside
    @monthly_set_aside ||= savings_categories.sum(&:monthly)
  end

  def savings_rate
    return nil unless monthly_income.positive?

    (monthly_surplus / monthly_income * 100).round
  end

  def net_worth_money
    balance_sheet.net_worth_money
  end

  def account_count
    balance_sheet.account_groups.sum { |group| group.accounts.size }
  end

  def asset_accounts
    @asset_accounts ||= balance_sheet.assets.account_groups.flat_map(&:accounts)
      .map { |row| Asset.new(id: row.account.id, name: row.account.name, amount: row.converted_balance.to_d) }
      .select { |asset| asset.amount.positive? }
      .sort_by { |asset| -asset.amount }
  end

  def asset(id)
    asset_accounts.find { |asset| asset.id.to_s == id.to_s }
  end

  # Goals a scenario can be projected against, and that a loan can buy.
  def goals
    @goals ||= Scenario::Projection.eligible_goals(Goal.active_prepared_for(family))
  end

  def goal(id)
    goals.find { |goal| goal.id.to_s == id.to_s }
  end

  def expense_category(key)
    expense_categories.find { |category| category.key.to_s == key.to_s }
  end

  private
    def statement
      @statement ||= IncomeStatement.new(family, user: user)
    end

    def balance_sheet
      @balance_sheet ||= family.balance_sheet(user: user)
    end

    def spending_flows
      @spending_flows ||= category_flows(:expense)
    end

    def savings_key?(key)
      savings_keys.include?(key.to_s)
    end

    def savings_keys
      @savings_keys ||= begin
        contributions = family.categories.roots.where(name: Category.all_investment_contributions_names).pluck(:id)
        (Array(family.scenario_savings_category_ids) + contributions).map(&:to_s).push("other_investments").to_set
      end
    end

    def category_flows(side)
      IncomeStatement::CategoryNetting.new(statement, period: period).groups.filter_map do |group|
        total = IncomeStatement::CategoryNetting.side_total(group, side).to_d
        next unless total.positive?

        category = group[:category]
        CategoryFlow.new(
          key: IncomeStatement::CategoryNetting.key(category).to_s,
          name: category.name,
          color: category.color,
          monthly: total / window_months
        )
      end.sort_by { |flow| -flow.monthly }
    end
end
