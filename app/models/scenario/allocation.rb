# How a scenario splits the household's monthly savings between goals, either
# as percentages of whatever is saved or as fixed monthly amounts in the family
# currency. Stored in `scenarios.allocation` (JSONB); an empty hash is the
# default, an equal percentage for every goal still being saved for, and this
# PORO is the only reader and writer of that shape.
#
# Goals are passed in as Scenario::Projection objects, which know whether a
# goal is still being saved for.
class Scenario::Allocation
  MODES = %w[percent amount].freeze
  # Shares are shown and stored to two decimals, so three equal ones add up to
  # 99.99% and rounding must not read as an error or as unassigned money.
  PERCENT_TOLERANCE = 0.05.to_d

  attr_reader :mode

  def self.from_h(hash)
    hash = hash.to_h.stringify_keys
    new(mode: hash["mode"], shares: hash["shares"])
  end

  def initialize(mode: nil, shares: nil)
    @mode = MODES.include?(mode) ? mode : MODES.first
    @stored = (shares.is_a?(Hash) ? shares : {}).to_h { |goal_id, share| [ goal_id.to_s, decimal(share) ] }
  end

  def to_h
    return {} unless custom?

    { "mode" => mode, "shares" => @stored.transform_values { |share| share.frac.zero? ? share.to_i : share.to_f } }
  end

  def custom?
    @stored.any?
  end

  def percent?
    mode == "percent"
  end

  # Goal id => percentage or monthly amount. The share of a goal that is gone
  # (deleted, or completed) moves to the others, the way a goal's share does
  # once a projection reaches it.
  def shares(projections)
    return equal_shares(projections, 100.to_d) unless custom?

    own = projections.to_h { |projection| [ projection.id, @stored.fetch(projection.id, 0.to_d) ] }
    gone = @stored.values.sum(0.to_d) - own.values.sum(0.to_d)
    return own unless gone.positive?

    total = own.values.sum(0.to_d)
    return equal_shares(projections, gone) if total.zero?

    own.transform_values { |share| share * (total + gone) / total }
  end

  def total(projections)
    shares(projections).values.sum(0.to_d)
  end

  # The part of a month's savings that goes to goals at all. Fixed amounts
  # come out of the recurring savings, shrinking together when there isn't
  # enough, while one-off money is split in the same proportions on top.
  def assigned(projections, regular:, one_off: 0.to_d)
    total = total(projections)
    return 0.to_d unless total.positive?
    return (regular + one_off) * [ total, 100 ].min / 100 if percent?

    [ regular, total ].min + one_off
  end

  # Divides `amount` between `open` goals by their shares. When only goals
  # without a share are left, they take it equally, so "everything into this
  # goal first, then the other" works as 100% and 0%.
  def split(amount, projections, open: projections)
    shares = shares(projections).slice(*open.map(&:id))
    total = shares.values.sum(0.to_d)
    return shares.transform_values { |share| amount * share / total } if total.positive?

    equal_shares(open, amount)
  end

  # Monthly amount each goal gets out of `regular` savings.
  def monthly(projections, regular)
    open = projections.reject(&:reached?)
    split(assigned(projections, regular: regular), projections, open: open)
  end

  # Applies the builder's form. Switching between percentages and amounts
  # converts the submitted numbers at the given monthly savings, so the split
  # stays the same. Shares left at the equal default aren't stored, so a goal
  # added later still gets its part.
  def assign(params, projections, regular:)
    params = params.to_h.stringify_keys
    submitted = params["shares"].to_h.stringify_keys
    current = shares(projections)
    next_mode = MODES.include?(params["mode"]) ? params["mode"] : mode
    values = projections.to_h do |projection|
      [ projection.id, submitted.key?(projection.id) ? decimal(submitted[projection.id]) : current.fetch(projection.id, 0.to_d).round(2) ]
    end
    values = convert(values, next_mode, regular) if next_mode != mode

    if next_mode == "percent"
      default = equal_shares(projections, 100.to_d).transform_values { |share| share.round(2) }
      return self.class.new if values == default || values.values.all?(&:zero?) && !percent?
    end

    self.class.new(mode: next_mode, shares: values)
  end

  def errors
    errors = []
    errors << :negative if @stored.values.any?(&:negative?)
    errors << :over_100 if percent? && @stored.values.sum(0.to_d) > 100 + PERCENT_TOLERANCE
    errors
  end

  def valid?
    errors.empty?
  end

  private
    def equal_shares(projections, amount)
      saving = projections.select(&:saving?)
      projections.to_h { |projection| [ projection.id, saving.include?(projection) ? amount / saving.size : 0.to_d ] }
    end

    def convert(values, to, regular)
      if to == "amount"
        values.transform_values { |share| ([ regular, 0 ].max * share / 100).round }
      else
        whole = [ regular, values.values.sum(0.to_d) ].max
        values.transform_values { |share| whole.positive? ? (share / whole * 100).floor(2) : 0.to_d }
      end.transform_values(&:to_d)
    end

    def decimal(value)
      number = BigDecimal(value.to_s.strip.presence || "0")
      number.finite? ? number : 0.to_d
    rescue ArgumentError
      0.to_d
    end
end
