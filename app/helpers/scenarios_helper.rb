module ScenariosHelper
  # The scenario's own name, or one built from its levers ("Freelance ₺50K/mo
  # + 10% raise in Mar 2027").
  def scenario_name(scenario, baseline)
    scenario.name.presence || scenario_auto_name(scenario, baseline)
  end

  def scenario_auto_name(scenario, baseline)
    levers = scenario.lever_objects
    cuts = levers.select { |lever| lever.kind == "cut" }
    parts = levers.filter_map do |lever|
      next lever_short_name(lever, baseline) unless lever.kind == "cut"
      next unless lever.equal?(cuts.first)

      names = cuts.map { |cut| baseline.expense_category(cut.category_id)&.name&.downcase || t("scenarios.levers.spending") }.uniq
      if cuts.size > 1
        t("scenarios.names.cut_many", categories: names.to_sentence)
      else
        t("scenarios.names.cut_one", category: names.first, pct: format_pct(lever.pct))
      end
    end

    case parts.size
    when 0 then t("scenarios.names.new")
    when 1 then parts.first
    when 2 then t("scenarios.names.two", first: parts.first, second: lowercase_first(parts.second))
    else t("scenarios.names.more", first: parts.first, count: parts.size - 1)
    end
  end

  def lever_title(lever)
    t("scenarios.levers.kinds.#{lever.kind}.title")
  end

  def lever_description(kind)
    t("scenarios.levers.kinds.#{kind}.description")
  end

  # Short line for scenario cards and the changes list.
  def lever_summary(lever, baseline)
    amount = compact_money(lever.amount, baseline)
    case lever.kind
    when "extra"
      label = lowercase_first(lever.label || t("scenarios.levers.kinds.extra.title"))
      t("scenarios.summary.extra_#{frequency_key(lever)}", amount: amount, label: label)
    when "salary"
      lever.pct.negative? ? t("scenarios.summary.salary_cut", pct: format_pct(lever.pct.abs)) : t("scenarios.summary.salary_raise", pct: format_pct(lever.pct))
    when "earner"
      t("scenarios.summary.earner", amount: amount, name: lever.name || t("scenarios.levers.kinds.earner.title"))
    when "pause"
      length = pause_length(lever)
      base = lever.pct >= 100 ? t("scenarios.summary.pause_full") : t("scenarios.summary.pause_partial", pct: format_pct(lever.pct))
      length ? t("scenarios.summary.for_duration", text: base, duration: duration_label(length)) : base
    when "expense"
      label = lowercase_first(lever.label || t("scenarios.levers.kinds.expense.title"))
      t("scenarios.summary.expense_#{frequency_key(lever)}", amount: amount, label: label)
    when "cut"
      t("scenarios.summary.cut", pct: format_pct(lever.pct), category: baseline.expense_category(lever.category_id)&.name || t("scenarios.levers.spending"))
    when "sell"
      t("scenarios.summary.sell", name: baseline.asset(lever.account_id)&.name || t("scenarios.cashflow.asset"), amount: amount)
    when "loan"
      label = lowercase_first(lever.label || t("scenarios.levers.defaults.loan_label"))
      goal = lever.funds_goal? && baseline.goal(lever.goal_id)
      if goal
        t("scenarios.summary.loan_for_goal", amount: amount, label: label, goal: goal.name, payment: compact_money(lever.loan_payment, baseline))
      else
        t("scenarios.summary.loan", amount: amount, label: label, payment: compact_money(lever.loan_payment, baseline))
      end
    when "purchase"
      t("scenarios.summary.purchase", goal: purchase_goal_name(lever, baseline), rate: loan_rate_label(lever), term: lever.term)
    when "return"
      t("scenarios.summary.return", rate: format_pct(lever.rate))
    when "surplus"
      t("scenarios.summary.surplus", amount: amount)
    end
  end

  def lever_when(lever, baseline)
    start = lever.start.present? ? month_label(lever.start_offset(today: baseline.today), baseline) : t("scenarios.when.now")

    if lever.purchase?
      lever.start.present? ? t("scenarios.when.purchase_from", start: start) : t("scenarios.when.purchase_asap")
    elsif lever.kind == "loan"
      t("scenarios.when.loan", start: start, finish: month_label(lever.loan_payoff_offset(today: baseline.today), baseline), count: lever.term)
    elsif lever.once?
      t("scenarios.when.once", start: start)
    elsif lever.kind.in?(%w[salary return])
      t("scenarios.when.from", start: start)
    elsif lever.end_month.present?
      t("scenarios.when.range", start: start, finish: month_label(lever.end_offset(today: baseline.today), baseline))
    else
      t("scenarios.when.from", start: start)
    end
  end

  # When a purchase happens and what it borrows, from its plan.
  def purchase_when(plan, baseline)
    return t("scenarios.when.purchase_none", years: Scenario::Projection::HORIZON_MONTHS / 12) if plan.nil?
    return t("scenarios.when.purchase_cash", month: month_label(plan.month, baseline)) unless plan.loan.positive?

    t("scenarios.when.purchase", month: month_label(plan.month, baseline), loan: compact_money(plan.loan, baseline))
  end

  # The surplus change a lever makes, signed, or the rate for a return lever.
  # A purchase shows the repayment its plan works out.
  def lever_impact_label(lever, analysis, plan: nil)
    if lever.purchase?
      return "—" unless plan&.payment&.positive?

      return t("scenarios.impact.monthly", amount: "−#{format_money(Money.new(plan.payment, analysis.baseline.currency), precision: 0)}")
    end
    return t("scenarios.impact.rate", rate: format_pct(lever.rate)) if lever.kind == "return"
    return t("scenarios.impact.monthly", amount: "−#{format_money(Money.new(lever.loan_payment, analysis.baseline.currency), precision: 0)}") if lever.kind == "loan"

    impact = analysis.lever_impact(lever)
    sign = impact.negative? ? "−" : "+"
    amount = "#{sign}#{format_money(Money.new(impact.abs, analysis.baseline.currency), precision: 0)}"
    if lever.once?
      amount
    elsif lever.field?("freq") && lever.frequency == "yearly"
      t("scenarios.impact.yearly", amount: amount)
    else
      t("scenarios.impact.monthly", amount: amount)
    end
  end

  def lever_impact_class(lever, analysis, plan: nil)
    return (plan&.payment&.positive? ? "text-destructive" : "text-secondary") if lever.purchase?
    return "text-secondary" if lever.kind == "return"
    return "text-destructive" if lever.kind == "loan"

    analysis.lever_impact(lever).negative? ? "text-destructive" : "text-success"
  end

  def delta_label(delta)
    case delta.kind
    when :sooner then t("scenarios.delta.sooner", duration: duration_label(delta.months))
    when :later then t("scenarios.delta.later", duration: duration_label(delta.months))
    when :same then t("scenarios.delta.same")
    when :not_reached then t("scenarios.delta.not_reached")
    when :newly_reachable then t("scenarios.delta.newly_reachable")
    else t("scenarios.delta.out_of_range")
    end
  end

  def delta_pill(delta)
    render DS::Pill.new(label: delta_label(delta), tone: delta.tone, marker: false)
  end

  def reach_label(reach, baseline)
    reach.nil? ? "—" : month_label(reach, baseline)
  end

  def duration_label(months)
    return "—" if months.nil?
    return t("scenarios.duration.now") if months.zero?

    years, rest = months.divmod(12)
    [
      (t("scenarios.duration.years", count: years) if years.positive?),
      (t("scenarios.duration.months", count: rest) if rest.positive?)
    ].compact.join(" ")
  end

  def month_label(offset, baseline)
    l(baseline.today.beginning_of_month + offset.months, format: "%b %Y")
  end

  # K/M shorthand ("₺50K") for chips, chart labels and automatic names.
  def compact_money(amount, baseline)
    amount = amount.to_d
    symbol = Money::Currency.new(baseline.currency).symbol
    value = amount.abs
    short = if value >= 1_000_000
      "#{trim_number(value / 1_000_000)}M"
    elsif value >= 1_000
      "#{trim_number(value / 1_000)}K"
    else
      value.round.to_i.to_s
    end
    "#{"−" if amount.negative?}#{symbol}#{short}"
  end

  # Whole amount in the family currency, for the split between goals.
  def scenario_money(amount, baseline)
    format_money(Money.new(amount, baseline.currency), precision: 0)
  end

  # Monthly savings no goal gets, or nil when it's only rounding.
  def unassigned_savings(allocation, projections, savings)
    return unless savings.positive?
    return if allocation.percent? && allocation.total(projections) >= 100 - Scenario::Allocation::PERCENT_TOLERANCE

    left = savings - allocation.assigned(projections, regular: savings)
    left if left >= 1
  end

  def format_pct(value)
    trim_number(value.to_d)
  end

  def lever_rate_range(lever)
    return Scenario::Lever::LOAN_RATE_RANGES[lever.rate_period] if lever.kind.in?(%w[loan purchase])

    Scenario::Lever::RANGES.dig(lever.kind, "rate")
  end

  # Number inputs need a dot decimal whatever the locale.
  def input_number(value)
    value = value.to_d
    value.frac.zero? ? value.to_i : value.to_f
  end

  # Series data for the scenario projection chart controller. Each line stops
  # at the month it reaches the goal.
  def projection_series(analysis, scenarios_with_results, goal = analysis.goal)
    base = analysis.baseline_result(goal)
    [ { id: "baseline", name: t("scenarios.baseline"), color: "baseline", values: values_until_reach(base), reach: base.reach, dashed: true } ] +
      scenarios_with_results.map do |scenario, result|
        { id: scenario.id, name: scenario_name(scenario, analysis.baseline), color: scenario.color, values: values_until_reach(result), reach: result.reach }
      end
  end

  def projection_chart_data(analysis, series, x_max:, goal: analysis.goal)
    {
      series: series,
      target: analysis.projection(goal).target.to_f,
      x_max: x_max,
      start: analysis.baseline.today.beginning_of_month.iso8601,
      currency: analysis.baseline.currency,
      goal_label: t("scenarios.chart.goal")
    }
  end

  private
    def values_until_reach(result)
      values = result.reach ? result.values.first(result.reach + 1) : result.values
      values.map(&:to_f)
    end

    def frequency_key(lever)
      lever.once? ? "once" : lever.frequency
    end

    def pause_length(lever)
      first = Scenario::Lever.month_offset(lever.start)
      last = Scenario::Lever.month_offset(lever.end_month)
      last - first + 1 if first && last && last >= first
    end

    def lever_short_name(lever, baseline)
      amount = compact_money(lever.amount, baseline)
      case lever.kind
      when "extra"
        label = lever.label || t("scenarios.levers.kinds.extra.title")
        t("scenarios.names.extra_#{frequency_key(lever)}", label: upcase_first(label), amount: amount)
      when "salary"
        name = lever.pct.negative? ? t("scenarios.names.salary_cut", pct: format_pct(lever.pct.abs)) : t("scenarios.names.salary_raise", pct: format_pct(lever.pct))
        lever.start.present? ? t("scenarios.names.in_month", text: name, month: month_label(lever.start_offset(today: baseline.today), baseline)) : name
      when "earner" then t("scenarios.names.earner", name: lever.name || t("scenarios.levers.kinds.earner.title"), amount: amount)
      when "pause"
        length = pause_length(lever)
        length ? t("scenarios.names.pause_for", duration: duration_label(length)) : t("scenarios.names.pause")
      when "expense"
        label = upcase_first(lever.label || t("scenarios.levers.kinds.expense.title"))
        t("scenarios.names.expense_#{frequency_key(lever)}", label: label, amount: amount)
      when "sell" then t("scenarios.names.sell", name: baseline.asset(lever.account_id)&.name || t("scenarios.cashflow.asset"))
      when "loan" then t("scenarios.names.loan", label: upcase_first(lever.label || t("scenarios.levers.defaults.loan_label")), amount: amount)
      when "purchase" then t("scenarios.names.purchase", goal: purchase_goal_name(lever, baseline))
      when "return" then t("scenarios.names.return", rate: format_pct(lever.rate))
      when "surplus" then t("scenarios.names.surplus", amount: amount)
      end
    end

    def purchase_goal_name(lever, baseline)
      baseline.goal(lever.goal_id)&.name || t("scenarios.levers.goal")
    end

    def loan_rate_label(lever)
      t("scenarios.summary.rate_#{lever.rate_period}", rate: format_pct(lever.rate))
    end

    def trim_number(value)
      rounded = value.to_d.round(1)
      rounded.frac.zero? ? rounded.to_i.to_s : number_with_precision(rounded, precision: 1)
    end

    def lowercase_first(text)
      text.to_s.sub(/\A./) { |char| char.downcase }
    end

    def upcase_first(text)
      text.to_s.sub(/\A./) { |char| char.upcase }
    end
end
