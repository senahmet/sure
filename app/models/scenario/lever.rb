# One "what if" change inside a scenario: extra income, a raise, a new loan
# and so on. Levers are stored as hashes in `scenarios.levers` (JSONB) because
# each kind carries a different set of fields; this PORO is the only reader
# and writer of that shape, so unknown keys never reach the column.
#
# Dates are calendar months ("YYYY-MM"). Projections count months from the
# current one, so `start_offset` 0 means "this month".
class Scenario::Lever
  KINDS = %w[extra salary earner pause expense loan purchase cut sell return surplus].freeze
  # Kinds a scenario can hold at most one of.
  SINGLE_KINDS = %w[surplus].freeze
  FREQUENCIES = %w[weekly monthly yearly once].freeze
  RATE_PERIODS = %w[monthly yearly].freeze

  FIELDS = {
    "extra" => %w[label amount freq start end into_goal_id],
    "salary" => %w[pct start],
    "earner" => %w[name amount start end],
    "pause" => %w[pct start end],
    "expense" => %w[label amount freq start end],
    "loan" => %w[label goal_id amount down rate rate_period term start],
    "purchase" => %w[label goal_id down_pct rate rate_period term start],
    "cut" => %w[category_id pct start end],
    "sell" => %w[account_id amount start into_goal_id],
    "return" => %w[rate start],
    "surplus" => %w[amount start end]
  }.freeze

  ICONS = {
    "extra" => "banknote",
    "salary" => "trending-up",
    "earner" => "user-plus",
    "pause" => "circle-pause",
    "expense" => "receipt",
    "loan" => "landmark",
    "purchase" => "house",
    "cut" => "scissors",
    "sell" => "tag",
    "return" => "percent",
    "surplus" => "piggy-bank"
  }.freeze

  NUMERIC_FIELDS = %w[amount down down_pct pct rate term].freeze
  MONTH_FORMAT = /\A\d{4}-(0[1-9]|1[0-2])\z/

  # Inclusive bounds; anything outside is a validation error rather than a
  # silent clamp, so the builder can say which field is wrong.
  RANGES = {
    "salary" => { "pct" => -100..1000 },
    "pause" => { "pct" => 0..100 },
    "cut" => { "pct" => 0..100 },
    "return" => { "rate" => -50..100 },
    "loan" => { "term" => 1..600 },
    "purchase" => { "term" => 1..600, "down_pct" => 0..100 }
  }.freeze

  LOAN_RATE_RANGES = { "monthly" => 0..20, "yearly" => 0..200 }.freeze

  attr_reader :attributes

  def self.from_h(hash)
    new(hash.to_h.stringify_keys)
  end

  # A new lever with defaults sized to the family's own figures, so the live
  # preview moves the moment a change is added.
  def self.build(kind, baseline:, today: Date.current, goal_id: nil)
    raise ArgumentError, "unknown lever kind #{kind.inspect}" unless KINDS.include?(kind)

    income = baseline.monthly_income.to_d
    soon = month_key(today.next_month)
    later = month_key(today + 6.months)

    defaults = case kind
    when "extra" then { "label" => I18n.t("scenarios.levers.defaults.extra_label"), "amount" => rounded(income * 0.1), "freq" => "monthly", "start" => soon, "end" => "" }
    when "salary" then { "pct" => 10, "start" => later }
    when "earner" then { "name" => I18n.t("scenarios.levers.defaults.earner_name"), "amount" => rounded(income * 0.5), "start" => later, "end" => "" }
    when "pause" then { "pct" => 100, "start" => later, "end" => month_key(today + 11.months) }
    when "expense" then { "label" => I18n.t("scenarios.levers.defaults.expense_label"), "amount" => rounded(income * 0.1), "freq" => "monthly", "start" => soon, "end" => "" }
    when "loan" then { "label" => I18n.t("scenarios.levers.defaults.loan_label"), "amount" => rounded(income * 6), "down" => 0, "rate" => 3, "rate_period" => "monthly", "term" => 36, "start" => later }
    when "purchase"
      goal_id = (baseline.goal(goal_id) || baseline.goals.first)&.id
      { "label" => I18n.t("scenarios.levers.defaults.purchase_label"), "goal_id" => goal_id.to_s, "down_pct" => 20, "rate" => 3, "rate_period" => "monthly", "term" => 120, "start" => "" }
    when "cut" then { "category_id" => baseline.expense_categories.first&.key.to_s, "pct" => 20, "start" => soon, "end" => "" }
    when "sell"
      account = baseline.asset_accounts.first
      { "account_id" => account&.id.to_s, "amount" => rounded(account&.amount.to_d), "start" => later }
    when "return" then { "rate" => 5, "start" => soon }
    when "surplus" then { "amount" => baseline.monthly_surplus.to_d.round.to_i, "start" => month_key(today), "end" => "" }
    end

    new({ "id" => SecureRandom.hex(4), "kind" => kind }.merge(defaults))
  end

  def self.month_key(date)
    date.strftime("%Y-%m")
  end

  # Two significant figures: 48,213 becomes 48,000.
  def self.rounded(amount)
    amount = amount.to_d
    return 0 unless amount.positive?

    step = 10**[ Math.log10(amount).floor - 1, 0 ].max
    ((amount / step).round * step).to_i
  end

  def self.month_offset(key, today: Date.current)
    return nil unless key.to_s.match?(MONTH_FORMAT)

    year, month = key.split("-").map(&:to_i)
    (year * 12 + month - 1) - (today.year * 12 + today.month - 1)
  end

  def initialize(attributes)
    kind = attributes["kind"].to_s
    allowed = %w[id kind] + FIELDS.fetch(kind, [])
    @attributes = attributes.slice(*allowed).to_h do |key, value|
      [ key, NUMERIC_FIELDS.include?(key) ? numeric(value) : value.to_s.strip ]
    end
    @attributes["id"] = SecureRandom.hex(4) if @attributes["id"].blank?
  end

  # Merge submitted form values over the stored ones, keeping only this
  # kind's fields.
  def assign(params)
    self.class.new(attributes.merge(params.to_h.stringify_keys.except("id", "kind")))
  end

  def to_h
    attributes
  end

  def id = attributes["id"]
  def kind = attributes["kind"]
  def label = attributes["label"].presence
  def name = attributes["name"].presence
  def category_id = attributes["category_id"].presence
  def account_id = attributes["account_id"].presence
  def goal_id = attributes["goal_id"].presence
  def amount = attributes["amount"].to_d
  def down = attributes["down"].to_d
  def down_pct = attributes["down_pct"].to_d
  def pct = attributes["pct"].to_d
  def rate = attributes["rate"].to_d
  def term = [ attributes["term"].to_i, 1 ].max
  def start = attributes["start"].presence
  def end_month = attributes["end"].presence

  def field?(field)
    FIELDS.fetch(kind, []).include?(field)
  end

  def icon
    ICONS.fetch(kind, "sparkles")
  end

  # A sale or cut whose account or category is gone from the baseline (deleted,
  # or no longer an asset or a spending category in the window). Projections
  # leave it out instead of counting money that no longer exists.
  def missing_reference?(baseline)
    case kind
    when "sell" then baseline.asset(account_id).nil?
    when "cut" then baseline.expense_category(category_id).nil?
    when "loan" then goal_id.present? && baseline.goal(goal_id).nil?
    when "purchase" then baseline.goal(goal_id).nil?
    else false
    end
  end

  # A loan taken out to buy a goal (a mortgage for a home goal). Its money
  # goes into that purchase, so it is not household cash: it counts toward
  # the goal in the month it is drawn, the down payment is the goal's own
  # savings, and the repayments begin once the purchase is made.
  def funds_goal?(goal = nil)
    kind == "loan" && goal_id.present? && (goal.nil? || goal_id == goal.id.to_s)
  end

  # Buying a goal with a loan once it is affordable. Projections never use it
  # directly: Scenario::Purchase works out the month and the loan, and the
  # analysis swaps it for the goal-funding loan that comes out of that.
  def purchase?
    kind == "purchase"
  end

  def once?
    (kind.in?(%w[extra expense]) && attributes["freq"] == "once") || kind == "sell"
  end

  # Money that doesn't come or go every month, so it isn't part of the
  # recurring savings. A loan's own line here is its payout.
  def irregular?
    once? || kind == "loan" || (kind.in?(%w[extra expense]) && frequency == "yearly")
  end

  # The goal one-off money goes to in full; nil splits it like the savings.
  def into_goal_id
    attributes["into_goal_id"].presence if once?
  end

  def frequency
    attributes["freq"].presence || "monthly"
  end

  # Loans saved before the rate period existed used a yearly rate.
  def rate_period
    attributes["rate_period"].presence || "yearly"
  end

  def monthly_rate
    rate_period == "monthly" ? rate / 100 : rate / 1200
  end

  def start_offset(today: Date.current)
    [ self.class.month_offset(start, today: today) || 0, 0 ].max
  end

  def end_offset(today: Date.current)
    self.class.month_offset(end_month, today: today)
  end

  def active?(month, today: Date.current)
    return false if month < start_offset(today: today)

    last = end_offset(today: today)
    last.nil? || month <= last
  end

  # Cash this lever adds (income kinds) or spends (expense kinds) in `month`.
  # Weekly amounts are spread evenly over the months; a yearly one lands in
  # the start month and every twelve months after it.
  def amount_at(month, today: Date.current)
    first = start_offset(today: today)
    return (month == first ? amount : 0) if once?
    return 0 unless active?(month, today: today)

    case frequency
    when "weekly" then amount * 52 / 12
    when "yearly" then ((month - first) % 12).zero? ? amount : 0
    else amount
    end
  end

  # A surplus override replaces the baseline's monthly savings while it is
  # active; other levers still move the surplus on top of it.
  def surplus_override?
    kind == "surplus"
  end

  # First month the lever's lasting effect applies. A loan's money arrives
  # in its start month and the payments begin the month after.
  def effect_offset(today: Date.current)
    start_offset(today: today) + (kind == "loan" ? 1 : 0)
  end

  # Level monthly payment on an amortizing loan.
  def loan_payment
    payment_for(amount)
  end

  def payment_for(principal)
    principal = principal.to_d
    return principal / term if monthly_rate.zero?

    principal * monthly_rate / (1 - (1 + monthly_rate)**-term)
  end

  def loan_total_interest
    [ loan_payment * term - amount, 0 ].max
  end

  def loan_payoff_offset(today: Date.current)
    start_offset(today: today) + term
  end

  # The loan pays out in its start month, when any down payment is also
  # spent, then `term` level payments follow, the first a month later.
  def loan_at(month, today: Date.current)
    elapsed = month - start_offset(today: today)
    {
      proceeds: elapsed.zero? ? amount : 0,
      down: elapsed.zero? ? down : 0,
      payment: elapsed.between?(1, term) ? loan_payment : 0
    }
  end

  def errors
    errors = []
    errors << :kind unless KINDS.include?(kind)
    errors << :start if field?("start") && start.present? && !start.match?(MONTH_FORMAT)
    errors << :end if field?("end") && end_month.present? && !end_month.match?(MONTH_FORMAT)
    errors << :end if field?("end") && start.present? && end_month.present? && end_month < start
    errors << :pause_end if kind == "pause" && end_month.blank?
    errors << :freq if field?("freq") && !FREQUENCIES.include?(frequency)
    errors << :goal if purchase? && goal_id.blank?
    if kind.in?(%w[loan purchase])
      errors << :rate_period unless RATE_PERIODS.include?(rate_period)
      errors << :rate unless LOAN_RATE_RANGES.fetch(rate_period, LOAN_RATE_RANGES["yearly"]).cover?(rate)
    end
    # A surplus override may be negative: a month that runs at a shortfall.
    %w[amount down].each { |field| errors << field.to_sym if field?(field) && attributes[field].to_d.negative? && !surplus_override? }
    RANGES.fetch(kind, {}).each do |field, range|
      errors << field.to_sym unless range.cover?(attributes[field].to_d)
    end
    errors
  end

  def valid?
    errors.empty?
  end

  private
    def numeric(value)
      decimal = BigDecimal(value.to_s.strip.presence || "0")
      decimal.frac.zero? ? decimal.to_i : decimal.to_f
    rescue ArgumentError
      0
    end
end
