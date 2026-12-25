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

  def projections
    @all_projections ||= goals.map { |goal| projection(goal) }
  end

  # The baseline splits today's savings equally between goals.
  def baseline_result(for_goal = goal)
    simulation([], Scenario::Allocation.new).result(projection(for_goal))
  end

  def scenario_result(scenario, for_goal = goal)
    scenario_simulation(scenario).result(projection(for_goal))
  end

  def scenario_simulation(scenario)
    simulation(effective_levers(scenario), scenario.savings_allocation)
  end

  # The scenario's levers minus any whose account, category or goal has gone,
  # which the pages still list, with a warning, but no calculation counts. A
  # purchase becomes the goal-funding loan its plan works out, or drops out
  # when it is never affordable.
  def effective_levers(scenario)
    purchases = purchases(scenario)
    present_levers(scenario).filter_map { |lever| lever.purchase? ? purchases[lever.id].loan_lever : lever }
  end

  def purchase(scenario, lever)
    purchases(scenario)[lever.id]
  end

  def purchase_plan(scenario, lever)
    return nil if lever.missing_reference?(baseline)

    purchase(scenario, lever).plan
  end

  # Recurring monthly savings under a scenario in its reference month, the
  # figure the builder splits between goals.
  def monthly_savings(scenario)
    cashflow(scenario, reference_month(scenario)).regular_surplus
  end

  # What each goal gets a month out of those savings, by goal id.
  def monthly_split(scenario)
    scenario.savings_allocation.monthly(projections, monthly_savings(scenario))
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
    def simulation(levers, allocation)
      @simulations ||= {}
      @simulations[[ levers.map(&:to_h), allocation.to_h ]] ||= Scenario::Simulation.new(baseline, projections, levers, allocation)
    end

    # Purchases by lever id, planned in the order they happen: once one is
    # made its repayments come out of the savings the next one can use.
    def purchases(scenario)
      levers = present_levers(scenario)
      allocation = scenario.savings_allocation
      @purchases ||= {}
      @purchases[[ levers.map(&:to_h), allocation.to_h ]] ||= plan_purchases(levers, allocation)
    end

    def plan_purchases(levers, allocation)
      pending, settled = levers.partition(&:purchase?)
      done = {}

      while pending.any?
        candidates = pending.map do |lever|
          projection = projection(baseline.goal(lever.goal_id))
          Scenario::Purchase.new(projection, lever, settled, savings_path: simulation(settled, allocation).result(projection).values)
        end
        first = candidates.select(&:plan).min_by.with_index { |purchase, index| [ purchase.plan.month, index ] }
        return done.merge(candidates.index_by { |purchase| purchase.lever.id }) unless first

        done[first.lever.id] = first
        settled += [ first.loan_lever ]
        pending -= [ first.lever ]
      end

      done
    end

    def present_levers(scenario)
      scenario.lever_objects.reject { |lever| lever.missing_reference?(baseline) }
    end
end
