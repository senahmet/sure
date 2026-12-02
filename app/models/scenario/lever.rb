# One "what if" change inside a scenario: extra income, a raise, a new loan
# and so on. Levers are stored as hashes in `scenarios.levers` (JSONB) because
# each kind carries a different set of fields; this PORO is the only reader
# and writer of that shape, so unknown keys never reach the column.
#
# Dates are calendar months ("YYYY-MM"). Projections count months from the
# current one, so `start_offset` 0 means "this month".
class Scenario::Lever
  KINDS = %w[extra salary earner pause expense loan cut sell return].freeze
  FREQUENCIES = %w[monthly once].freeze

  FIELDS = {
    "extra" => %w[label amount freq start end],
    "salary" => %w[pct start],
    "earner" => %w[name amount start end],
    "pause" => %w[pct start end],
    "expense" => %w[label amount freq start end],
    "loan" => %w[label amount down rate term start],
    "cut" => %w[category_id pct start end],
    "sell" => %w[account_id amount start],
    "return" => %w[rate start]
  }.freeze

  ICONS = {
    "extra" => "banknote",
    "salary" => "trending-up",
    "earner" => "user-plus",
    "pause" => "circle-pause",
    "expense" => "receipt",
    "loan" => "landmark",
    "cut" => "scissors",
    "sell" => "tag",
    "return" => "percent"
  }.freeze

  NUMERIC_FIELDS = %w[amount down pct rate term].freeze
  MONTH_FORMAT = /\A\d{4}-(0[1-9]|1[0-2])\z/

  # Inclusive bounds; anything outside is a validation error rather than a
  # silent clamp, so the builder can say which field is wrong.
  RANGES = {
    "salary" => { "pct" => -100..1000 },
    "pause" => { "pct" => 0..100 },
    "cut" => { "pct" => 0..100 },
    "return" => { "rate" => -50..100 },
    "loan" => { "rate" => 0..200, "term" => 1..600 }
  }.freeze

  attr_reader :attributes

  def self.from_h(hash)
    new(hash.to_h.stringify_keys)
  end

  # A new lever with defaults sized to the family's own figures, so the live
  # preview moves the moment a change is added.
  def self.build(kind, baseline:, today: Date.current)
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
    when "loan" then { "label" => I18n.t("scenarios.levers.defaults.loan_label"), "amount" => rounded(income * 6), "down" => rounded(income * 2), "rate" => 10, "term" => 36, "start" => later }
    when "cut" then { "category_id" => baseline.expense_categories.first&.key.to_s, "pct" => 20, "start" => soon, "end" => "" }
    when "sell"
      account = baseline.asset_accounts.first
      { "account_id" => account&.id.to_s, "amount" => rounded(account&.amount.to_d), "start" => later }
    when "return" then { "rate" => 5, "start" => soon }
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
  def amount = attributes["amount"].to_d
  def down = attributes["down"].to_d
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
    else false
    end
  end

  def once?
    (kind.in?(%w[extra expense]) && attributes["freq"] == "once") || kind == "sell"
  end

  def frequency
    attributes["freq"].presence || "monthly"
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
  def amount_at(month, today: Date.current)
    if once?
      month == start_offset(today: today) ? amount : 0
    else
      active?(month, today: today) ? amount : 0
    end
  end

  # Level monthly payment on an amortizing loan.
  def loan_payment
    principal = amount
    monthly_rate = rate / 1200
    return principal / term if monthly_rate.zero?

    principal * monthly_rate / (1 - (1 + monthly_rate)**-term)
  end

  def loan_total_interest
    [ loan_payment * term - amount, 0 ].max
  end

  def loan_payoff_offset(today: Date.current)
    start_offset(today: today) + term - 1
  end

  # Down payment in the first month, then `term` level payments.
  def loan_at(month, today: Date.current)
    elapsed = month - start_offset(today: today)
    down_payment = elapsed.zero? ? down : 0
    payment = elapsed >= 0 && elapsed < term ? loan_payment : 0
    { down: down_payment, payment: payment }
  end

  def errors
    errors = []
    errors << :kind unless KINDS.include?(kind)
    errors << :start if field?("start") && start.present? && !start.match?(MONTH_FORMAT)
    errors << :end if field?("end") && end_month.present? && !end_month.match?(MONTH_FORMAT)
    errors << :end if field?("end") && start.present? && end_month.present? && end_month < start
    errors << :pause_end if kind == "pause" && end_month.blank?
    errors << :freq if field?("freq") && !FREQUENCIES.include?(frequency)
    %w[amount down].each { |field| errors << field.to_sym if field?(field) && attributes[field].to_d.negative? }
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
