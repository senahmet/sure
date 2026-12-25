# Every goal's balance month by month over the scenario horizon.
#
# The household has one pool of monthly savings (income minus spending, with
# the scenario's changes applied) and the allocation divides it between goals,
# so the same money is never counted toward two of them. When a goal is
# reached its share moves to the goals still open. A month that runs at a
# shortfall takes the difference out of the goals' savings the same way; what
# they can't cover is carried and paid back before anything new is saved.
#
# The baseline is the same simulation without changes, on an equal split.
class Scenario::Simulation
  attr_reader :baseline, :projections, :levers, :allocation

  def initialize(baseline, projections, levers, allocation)
    @baseline = baseline
    @projections = projections
    @levers = levers
    @allocation = allocation
  end

  def result(projection)
    run
    Scenario::Projection::Result.new(values: @values[projection.id], reach: @reach[projection.id], target: projection.target)
  end

  # First month spending outruns income while a goal is still open, or nil.
  def shortfall_month
    run
    @shortfall_month
  end

  # First month the goals' savings can't cover a shortfall, or nil.
  def overdrawn_month
    run
    @overdrawn_month
  end

  private
    def run
      return if @values

      @balances = projections.to_h { |projection| [ projection.id, projection.current ] }
      @values = projections.to_h { |projection| [ projection.id, [] ] }
      @reach = {}
      @owed = 0.to_d

      (0..Scenario::Projection::HORIZON_MONTHS).each do |month|
        open = open_goals
        open.each { |projection| @balances[projection.id] += goal_loans(projection, month) }
        projections.each { |projection| @values[projection.id] << @balances[projection.id].round(2) }
        open.each { |projection| @reach[projection.id] = month if projection.reached?(@balances[projection.id]) }

        save_month(month, open_goals) if open_goals.any?
      end
    end

    def open_goals
      projections.reject { |projection| @reach.key?(projection.id) }
    end

    def save_month(month, open)
      growth = 1 + rate_at(month) / 1200
      open.each { |projection| @balances[projection.id] *= growth }

      flows = Scenario::Cashflow.new(baseline, levers, month, unbought_goal_ids: open.map(&:id))
      @shortfall_month ||= month if flows.surplus.negative?

      one_off = flows.one_off_surplus
      flows.earmarked.each do |goal_id, amount|
        projection = open.find { |candidate| candidate.id == goal_id }
        next unless projection

        added = [ amount, room(projection) ].min
        @balances[goal_id] += added
        one_off -= added
      end

      amount = allocation.assigned(projections, regular: flows.regular_surplus, one_off: one_off) - @owed
      @owed = 0.to_d
      if amount.negative?
        @owed = withdraw(-amount, open)
        @overdrawn_month ||= month if @owed > Scenario::Projection::REACH_TOLERANCE
      else
        deposit(amount, open)
      end
    end

    # Fills goals by share, moving on whatever one has no room for.
    def deposit(amount, open)
      spread(amount, open, ->(projection) { room(projection) }) { |id, part| @balances[id] += part }
    end

    # Takes money out by share and returns what the goals couldn't cover.
    def withdraw(amount, open)
      spread(amount, open, ->(projection) { [ @balances[projection.id], 0 ].max }) { |id, part| @balances[id] -= part }
    end

    def spread(amount, open, limit)
      limits = open.to_h { |projection| [ projection.id, limit.call(projection) ] }

      while amount.positive? && open.any?
        parts = allocation.split(amount, projections, open: open)
        break if parts.values.all?(&:zero?)

        full = open.select { |projection| parts[projection.id] >= limits[projection.id] }
        if full.empty?
          parts.each { |id, part| yield id, part }
          return 0.to_d
        end

        full.each do |projection|
          yield projection.id, limits[projection.id]
          amount -= limits[projection.id]
        end
        open -= full
      end

      amount
    end

    def room(projection)
      [ projection.target - @balances[projection.id], 0 ].max
    end

    def goal_loans(projection, month)
      levers.select { |lever| lever.funds_goal?(projection.goal) }
            .sum(0.to_d) { |lever| lever.loan_at(month, today: baseline.today)[:proceeds] }
    end

    # The latest active return lever wins over the baseline assumption.
    def rate_at(month)
      lever = levers.reverse.find { |candidate| candidate.kind == "return" && candidate.active?(month, today: baseline.today) }
      lever ? lever.rate : baseline.annual_return
    end
end
