# Everything the scenario pages compare: the baseline, the goals that can be
# projected, the goal being looked at, and memoized projections per scenario.
class Scenario::Analysis
  Delta = Data.define(:kind, :months) do
    def tone
      case kind
      when :sooner, :newly_reachable then :success
      when :later, :not_reached then :warning
      else :neutral
      end
    end
  end

  attr_reader :family, :baseline

  def initialize(family, user:, goal_id: nil, today: Date.current)
    @family = family
    @baseline = Scenario::Baseline.new(family, user: user, today: today)
    @goal_id = goal_id
  end

  def goals
    baseline.goals
  end

  def goal
    @goal ||= goals.find { |candidate| candidate.id.to_s == @goal_id.to_s } || goals.first
  end

  def projection(for_goal = goal)
    @projections ||= {}
    @projections[for_goal.id] ||= Scenario::Projection.new(baseline, for_goal)
  end

  def baseline_result(for_goal = goal)
    projection(for_goal).baseline_result
  end

  def result(levers, for_goal = goal)
    @results ||= {}
    @results[[ for_goal.id, levers.map(&:to_h) ]] ||= projection(for_goal).run(levers)
  end

  def scenario_result(scenario, for_goal = goal)
    result(effective_levers(scenario), for_goal)
  end

  # The scenario's levers minus any whose account, category or goal has gone,
  # which the pages still list, with a warning, but no calculation counts. A
  # purchase becomes the goal-funding loan its plan works out, or drops out
  # when it is never affordable.
  def effective_levers(scenario)
    levers = present_levers(scenario)
    levers.filter_map { |lever| lever.purchase? ? purchase(scenario, lever).loan_lever : lever }
  end

  def purchase(scenario, lever)
    others = present_levers(scenario).reject(&:purchase?)
    @purchases ||= {}
    @purchases[[ lever.to_h, others.map(&:to_h) ]] ||=
      Scenario::Purchase.new(projection(baseline.goal(lever.goal_id)), lever, others)
  end

  def purchase_plan(scenario, lever)
    return nil if lever.missing_reference?(baseline)

    purchase(scenario, lever).plan
  end

  def delta(base_reach, scenario_reach)
    if base_reach.nil? && scenario_reach.nil?
      Delta.new(kind: :out_of_range, months: nil)
    elsif scenario_reach.nil?
      Delta.new(kind: :not_reached, months: nil)
    elsif base_reach.nil?
      Delta.new(kind: :newly_reachable, months: nil)
    elsif scenario_reach < base_reach
      Delta.new(kind: :sooner, months: base_reach - scenario_reach)
    elsif scenario_reach > base_reach
      Delta.new(kind: :later, months: scenario_reach - base_reach)
    else
      Delta.new(kind: :same, months: 0)
    end
  end

  def scenario_delta(scenario, for_goal = goal)
    delta(baseline_result(for_goal).reach, scenario_result(scenario, for_goal).reach)
  end

  # Months to chart: up to the last reach date, since what happens after a
  # goal is met doesn't matter here, or the whole horizon when a line never
  # gets there.
  def x_max_for(reaches)
    horizon = Scenario::Projection::HORIZON_MONTHS
    return horizon if reaches.any?(&:nil?)

    ((reaches.max / 3.0).ceil * 3).clamp(6, horizon)
  end

  # Months the scenario's stats cover: those before it reaches the goal, or
  # the whole horizon when it never does.
  def months_until_reach(scenario, for_goal = goal)
    reach = for_goal && scenario_result(scenario, for_goal).reach
    reach.nil? ? Scenario::Projection::HORIZON_MONTHS : [ reach, 1 ].max
  end

  # The month the stats and Sankey describe: the latest month a lever's
  # lasting effect begins, so every change is in effect, but no later than
  # the last month before the goal is reached.
  def reference_month(scenario, for_goal = goal)
    latest = effective_levers(scenario).map { |lever| lever.effect_offset(today: baseline.today) }.max.to_i
    [ latest, months_until_reach(scenario, for_goal) - 1 ].min.clamp(0, Scenario::Projection::HORIZON_MONTHS)
  end

  def cashflow(scenario, month)
    Scenario::Cashflow.new(baseline, effective_levers(scenario), month)
  end

  def baseline_cashflow(month = 0)
    Scenario::Cashflow.new(baseline, [], month)
  end

  # Surplus change one lever makes in the month it starts. A purchase has no
  # start of its own; its plan says what it costs.
  def lever_impact(lever)
    return 0.to_d if lever.missing_reference?(baseline) || lever.purchase?

    month = lever.start_offset(today: baseline.today)
    Scenario::Cashflow.new(baseline, [ lever ], month).surplus - baseline.monthly_surplus
  end

  def month_date(offset)
    baseline.today.beginning_of_month + offset.months
  end

  private
    def present_levers(scenario)
      scenario.lever_objects.reject { |lever| lever.missing_reference?(baseline) }
    end
end
