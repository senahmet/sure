# One month of scenario cash flow as Sankey nodes and links, in the shape the
# dashboard's sankey-chart controller draws: income lines -> Cash Flow ->
# spending lines, with the surplus or shortfall as its own node.
#
# Node ids avoid the `income_` / `expense_` prefixes on purpose: those make the
# chart link a node to filtered transactions, and scenario lines are not real
# categories.
class Scenario::SankeyData
  SURPLUS_COLOR = "#10A861".freeze
  DEFICIT_COLOR = "#EC2222".freeze
  NEUTRAL_COLOR = "#737373".freeze

  def initialize(analysis, scenario, month)
    @analysis = analysis
    @scenario = scenario
    @flows = analysis.cashflow(scenario, month)
  end

  def as_json(*)
    @nodes, @links = [], []
    income_lines = @flows.income_lines.select { |line| line.amount.positive? }
    expense_lines = @flows.expense_lines.select { |line| line.amount.positive? }
    income = income_lines.sum(&:amount)
    expenses = expense_lines.sum(&:amount)
    capacity = [ income, expenses ].max

    unless capacity.zero?
      center = add_node("scenario_cash_flow", I18n.t("scenarios.sankey.cash_flow"), :cash_flow, capacity, 100, NEUTRAL_COLOR)
      income_lines.each_with_index do |line, index|
        node = add_node("scenario_in_#{index}", line.name, :income, line.amount, percentage(line.amount, capacity), color_for(line, :income))
        add_link(node, center, line.amount, capacity)
      end
      expense_lines.each_with_index do |line, index|
        node = add_node("scenario_out_#{index}", line.name, :expense, line.amount, percentage(line.amount, capacity), color_for(line, :expense))
        add_link(center, node, line.amount, capacity)
      end

      net = income - expenses
      if net.positive?
        node = add_node("scenario_surplus", I18n.t("scenarios.sankey.surplus"), :surplus, net, percentage(net, capacity), SURPLUS_COLOR)
        add_link(center, node, net, capacity)
      elsif net.negative?
        node = add_node("scenario_deficit", I18n.t("scenarios.sankey.shortfall"), :deficit, -net, percentage(-net, capacity), DEFICIT_COLOR)
        add_link(node, center, -net, capacity)
      end
    end

    {
      income: decimal(income), spending: decimal(expenses), net_savings: decimal(income - expenses),
      nodes: @nodes, links: @links,
      currency_symbol: Money::Currency.new(@analysis.baseline.currency).symbol
    }
  end

  private
    def color_for(line, side)
      return @scenario.color if line.scenario

      flows = side == :income ? @analysis.baseline.income_categories : @analysis.baseline.expense_categories
      flows.find { |flow| flow.name == line.name }&.color || NEUTRAL_COLOR
    end

    def add_node(id, name, kind, value, pct, color)
      @nodes << { id: id, name: name, kind: kind.to_s, value: decimal(value), percentage: decimal(pct), color: color }
      @nodes.size - 1
    end

    def add_link(source, target, value, capacity)
      @links << { source: source, target: target, value: decimal(value), percentage: decimal(percentage(value, capacity)) }
    end

    def percentage(value, total)
      total.zero? ? 0 : (value.to_d / total * 100).round(1)
    end

    def decimal(value)
      value.to_d.round(2).to_s("F")
    end
end
