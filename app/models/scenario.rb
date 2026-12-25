# A family's "what if" plan: a set of levers (extra income, a raise, a new
# loan, …) whose effect on goals is projected against the baseline. Nothing
# here touches real accounts or transactions.
class Scenario < ApplicationRecord
  COLORS = %w[#2E90FA #875BF7 #FF692E #F23E94 #06AED4 #10A861].freeze
  MAX_LEVERS = 20

  belongs_to :family

  validates :color, inclusion: { in: COLORS }
  validates :name, length: { maximum: 120 }
  validate :levers_must_be_valid
  validate :allocation_must_be_valid

  normalizes :name, with: ->(name) { name.strip.presence }

  scope :ordered, -> { order(:created_at, :id) }

  def self.next_color_for(family)
    used = family.scenarios.pluck(:color)
    COLORS.find { |color| used.exclude?(color) } || COLORS[used.size % COLORS.size]
  end

  # Combines the levers of several scenarios into a new, unsaved one.
  def self.merge(scenarios, family:)
    objects = scenarios.flat_map(&:lever_objects)
    # Keep only the last of each single-use kind (a surplus override).
    objects = objects.reject.with_index do |lever, index|
      lever.kind.in?(Scenario::Lever::SINGLE_KINDS) && objects.drop(index + 1).any? { |later| later.kind == lever.kind }
    end
    levers = objects.map { |lever| lever.to_h.merge("id" => SecureRandom.hex(4)) }
    # Splits can't be added up, so the last one that was set wins.
    allocation = scenarios.map(&:savings_allocation).reverse.find(&:custom?).to_h
    family.scenarios.new(color: next_color_for(family), levers: levers, allocation: allocation)
  end

  def lever_objects
    Array(levers).map { |hash| Scenario::Lever.from_h(hash) }
  end

  # How monthly savings are split between goals.
  def savings_allocation
    Scenario::Allocation.from_h(allocation)
  end

  def add_lever(kind, baseline:, goal_id: nil)
    return unless can_add_lever?(kind)

    self.levers = Array(levers) + [ Scenario::Lever.build(kind, baseline: baseline, goal_id: goal_id).to_h ]
  end

  # Single-use kinds (a surplus override) can only be added once.
  def can_add_lever?(kind)
    Scenario::Lever::SINGLE_KINDS.exclude?(kind) || lever_objects.none? { |lever| lever.kind == kind }
  end

  def remove_lever(lever_id)
    self.levers = Array(levers).reject { |hash| hash["id"] == lever_id }
  end

  # Applies submitted lever fields by id; ids not already on the scenario are
  # ignored, so a form can't smuggle in a lever.
  def assign_lever_params(params_by_id)
    return if params_by_id.blank?

    self.levers = lever_objects.map do |lever|
      submitted = params_by_id[lever.id]
      submitted ? lever.assign(submitted).to_h : lever.to_h
    end
  end

  def custom_name?
    name.present?
  end

  private
    def allocation_must_be_valid
      errors.add(:allocation, :invalid) unless savings_allocation.valid?
    end

    def levers_must_be_valid
      unless levers.is_a?(Array)
        errors.add(:levers, :invalid)
        return
      end

      errors.add(:levers, :too_many, count: MAX_LEVERS) if levers.size > MAX_LEVERS
      errors.add(:levers, :invalid) unless lever_objects.all?(&:valid?)
      if Scenario::Lever::SINGLE_KINDS.any? { |kind| lever_objects.count { |lever| lever.kind == kind } > 1 }
        errors.add(:levers, :invalid)
      end
    end
end
