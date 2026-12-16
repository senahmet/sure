# Monthly income and spending under a scenario for the next two years, or
# until it reaches the goal if that is sooner, in the shape the dashboard's
# bar-chart controller draws.
class Scenario::CashflowChart
  MONTHS = 24

  def initialize(analysis, scenario)
    @analysis = analysis
    @scenario = scenario
  end

  def months
    @months ||= [ MONTHS, @analysis.months_until_reach(@scenario) ].min
  end

  def bars
    (0...months).map do |month|
      flows = @analysis.cashflow(@scenario, month)
      date = @analysis.month_date(month)
      {
        label: I18n.l(date, format: "%b %Y"),
        short_label: I18n.l(date, format: "%b"),
        income: flows.income.to_f.round(2),
        expense: flows.expenses.to_f.round(2)
      }
    end
  end
end
