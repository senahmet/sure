class ScenariosController < ApplicationController
  before_action :require_preview_features!
  before_action :set_scenario, only: %i[show edit rename update destroy]
  before_action :set_analysis

  TABS = %w[projection cashflow sankey].freeze

  rescue_from ActiveRecord::RecordNotFound, with: :scenario_not_found

  def index
    @scenarios = Current.family.scenarios.ordered.to_a
    @breadcrumbs = plan_breadcrumb_prefix + [ [ t(".title"), nil ] ]
  end

  def show
    @tab = TABS.include?(params[:tab]) ? params[:tab] : TABS.first
    @breadcrumbs = scenario_breadcrumbs + [ [ helpers.scenario_name(@scenario, @analysis.baseline), nil ] ]
  end

  def create
    scenario = Current.family.scenarios.create!(color: Scenario.next_color_for(Current.family), levers: [])
    redirect_to edit_scenario_path(scenario, goal_id: @analysis.goal&.id)
  end

  def edit
    @breadcrumbs = scenario_breadcrumbs + [ [ helpers.scenario_name(@scenario, @analysis.baseline), nil ] ]
  end

  def rename
  end

  def update
    attrs = scenario_params
    @scenario.name = attrs[:name] if attrs.key?(:name)
    @scenario.name = nil if params[:reset_name].present?
    @scenario.color = attrs[:color] if attrs.key?(:color)
    @scenario.assign_lever_params(attrs[:levers].to_h)
    assign_allocation(attrs[:allocation]) if attrs[:allocation].present?
    @scenario.add_lever(params[:add_lever], baseline: @analysis.baseline, goal_id: @analysis.goal&.id) if Scenario::Lever::KINDS.include?(params[:add_lever])
    @scenario.remove_lever(params[:remove_lever]) if params[:remove_lever].present?

    if @scenario.save
      if params[:done].present?
        redirect_to scenario_path(@scenario, goal_id: @analysis.goal&.id)
      else
        redirect_to edit_scenario_path(@scenario, goal_id: @analysis.goal&.id)
      end
    else
      @breadcrumbs = scenario_breadcrumbs + [ [ helpers.scenario_name(@scenario, @analysis.baseline), nil ] ]
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @scenario.destroy!
    redirect_to scenarios_path(goal_id: @analysis.goal&.id), notice: t(".deleted")
  end

  def compare
    @scenarios = selected_scenarios
    return redirect_to(scenarios_path(goal_id: @analysis.goal&.id), alert: t(".select_two")) if @scenarios.size < 2

    @breadcrumbs = scenario_breadcrumbs + [ [ t(".title"), nil ] ]
  end

  def merge
    scenarios = selected_scenarios
    return redirect_to(scenarios_path(goal_id: @analysis.goal&.id), alert: t("scenarios.compare.select_two")) if scenarios.size < 2

    merged = Scenario.merge(scenarios, family: Current.family)
    if merged.save
      redirect_to scenario_path(merged, goal_id: @analysis.goal&.id), notice: t(".merged", count: scenarios.size)
    else
      redirect_to scenarios_path(goal_id: @analysis.goal&.id), alert: merged.errors.full_messages.to_sentence
    end
  end

  private
    def set_scenario
      @scenario = Current.family.scenarios.find(params[:id])
    end

    def set_analysis
      @analysis = Scenario::Analysis.new(Current.family, user: Current.user, goal_id: params[:goal_id])
    end

    def scenario_params
      params.fetch(:scenario, {}).permit(:name, :color, levers: {}, allocation: [ :mode, { shares: {} } ])
    end

    def assign_allocation(params)
      @scenario.allocation = @scenario.savings_allocation
        .assign(params, @analysis.projections, regular: @analysis.monthly_savings(@scenario)).to_h
    end

    # Keeps the order the user picked them in.
    def selected_scenarios
      ids = Array(params[:ids]).compact_blank.uniq
      found = Current.family.scenarios.where(id: ids).index_by { |scenario| scenario.id.to_s }
      ids.filter_map { |id| found[id.to_s] }
    end

    def scenario_breadcrumbs
      plan_breadcrumb_prefix + [ [ t("scenarios.index.title"), scenarios_path(goal_id: @analysis.goal&.id) ] ]
    end

    def scenario_not_found
      redirect_to scenarios_path, alert: t("scenarios.not_found")
    end
end
