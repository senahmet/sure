class Settings::ScenariosController < ApplicationController
  layout "settings"

  before_action :require_preview_features!

  def show
    @family = Current.family
    @savings_candidates = savings_candidates
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t(".page_title"), nil ] ]
  end

  # Family-wide: every member's projections use the same assumptions, so only
  # an admin may change them.
  def update
    @family = Current.family

    unless Current.user.admin?
      return redirect_to(settings_scenarios_path, alert: t(".admin_only"))
    end

    attrs = scenario_settings_params
    if attrs.key?(:scenario_savings_category_ids)
      attrs[:scenario_savings_category_ids] = savings_candidates.where(id: attrs[:scenario_savings_category_ids]).pluck(:id)
    end

    if @family.update(attrs)
      redirect_to settings_scenarios_path, notice: t(".saved")
    else
      redirect_to settings_scenarios_path, alert: @family.errors.full_messages.to_sentence
    end
  end

  private
    def scenario_settings_params
      params.require(:family).permit(:scenario_cashflow_window_months, :scenario_baseline_annual_return, scenario_savings_category_ids: [])
    end

    # Top-level categories the family can mark as savings. Investment
    # contributions always count, so they are not offered.
    def savings_candidates
      Current.family.categories.roots.where.not(name: Category.all_investment_contributions_names).alphabetically
    end
end
