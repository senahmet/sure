class Settings::ScenariosController < ApplicationController
  layout "settings"

  before_action :require_preview_features!

  def show
    @family = Current.family
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t(".page_title"), nil ] ]
  end

  # Family-wide: every member's projections use the same assumptions, so only
  # an admin may change them.
  def update
    @family = Current.family

    unless Current.user.admin?
      return redirect_to(settings_scenarios_path, alert: t(".admin_only"))
    end

    if @family.update(scenario_settings_params)
      redirect_to settings_scenarios_path, notice: t(".saved")
    else
      redirect_to settings_scenarios_path, alert: @family.errors.full_messages.to_sentence
    end
  end

  private
    def scenario_settings_params
      params.require(:family).permit(:scenario_cashflow_window_months, :scenario_baseline_annual_return)
    end
end
