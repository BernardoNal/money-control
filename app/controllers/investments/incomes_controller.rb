class Investments::IncomesController < ApplicationController
  before_action :set_income, only: %i[show edit update destroy]
  before_action :load_index_collections, only: :index
  before_action :load_form_collections, only: %i[new create edit update]

  def index
    load_index_view
    @income_modal = permitted_modal(params[:modal])
    @modal_income = income_for_modal(@income_modal) if @income_modal.present?
    load_form_collections if %w[new edit].include?(@income_modal)
  end

  def show
    redirect_to investments_incomes_path(tab: "list", modal: "show", income_id: @income.id)
  end

  def new
    redirect_to investments_incomes_path(tab: "list", modal: "new")
  end

  def create
    @income = Investments::Income.new(income_params)
    set_income_portfolio
    return if performed?

    if @income.save
      redirect_to investments_incomes_path(tab: "list", modal: "show", income_id: @income.id), notice: t(".created")
    else
      prepare_invalid_modal("new")
      render :index, status: :unprocessable_entity
    end
  end

  def edit
    redirect_to investments_incomes_path(tab: "list", modal: "edit", income_id: @income.id)
  end

  def update
    set_income_portfolio
    return if performed?

    if @income.update(income_params.except(:portfolio_id))
      redirect_to investments_incomes_path(tab: "list", modal: "show", income_id: @income.id), notice: t(".updated")
    else
      prepare_invalid_modal("edit")
      render :index, status: :unprocessable_entity
    end
  end

  def destroy
    @income.delete

    redirect_to investments_incomes_path,
                notice: t(".destroyed")
  end

  private

  def load_index_view
    @total_incomes = 10

    @selected_income_type = permitted_income_type(params[:income_type])
    @selected_asset = permitted_asset(params[:asset])
    @selected_portfolio = permitted_portifolio(params[:portfolio])
    @income_period = permitted_income_period(params[:income_period])
    @income_chart = permitted_income_chart(params[:income_chart])
    @incomes = policy_scope(Investments::Income)
      .includes(:asset, :portfolio)
    @incomes = @incomes.where(income_type: @selected_income_type) if @selected_income_type.present?
    @incomes = @incomes.where(asset: @selected_asset) if @selected_asset.present?
    @incomes = @incomes.where(portfolio: @selected_portfolio) if @selected_portfolio.present?
    @income_analytics = Investments::IncomeAnalyticsBuilder.call(
      incomes: @incomes,
      from_date: income_period_start(@income_period)
    )
    @pagination = Pagination.new(offset: params[:set], per_page: @total_incomes, total_count: @incomes.count)
    @visible_incomes = @pagination.apply(@incomes.order(payment_date: :desc))
  end

  def prepare_invalid_modal(modal)
    load_index_view
    @income_modal = modal
    @modal_income = @income
    load_form_collections
  end

  def permitted_modal(value)
    %w[new edit show].include?(value) ? value : nil
  end

  def income_for_modal(modal)
    return Investments::Income.new if modal == "new"

    policy_scope(Investments::Income).find(params[:income_id])
  rescue ActiveRecord::RecordNotFound
    redirect_to investments_incomes_path, alert: "Provento não encontrado ou indisponível."
    nil
  end

  def set_income
    @income = Investments::Income.find(params[:id])
    authorize @income
  end

  def set_income_portfolio
    portfolio_id = income_params[:portfolio_id]
    return if @income.persisted? && portfolio_id.blank?

    # Scope destination portfolios to the current user before changing ownership.
    @income.portfolio = current_user.investment_portfolios.find(portfolio_id)
  rescue ActiveRecord::RecordNotFound
    redirect_to root_path
  end

  def income_params
    params.require(:investments_income).permit(
      :portfolio_id,
      :asset_id,
      :income_type,
      :gross_amount,
      :tax_amount,
      :payment_date,
      :reference_date,
      :notes
    )
  end
  def load_index_collections
    @portfolios = Investments::Portfolio.where(user: current_user).order(:name).map { |portfolio| [portfolio.name, portfolio.id] }
    @assets = Investments::Asset.order(:symbol).map { |a| ["#{a.symbol} - #{a.name.first(20)}", a.id] }
    @income_types = income_options
  end


  def load_form_collections
    @portfolios = Investments::Portfolio.where(user: current_user)
                                    .order(:name)
                                    .map { |portfolio| [portfolio.name, portfolio.id] }

    @income_types = income_options
  end

  def income_options
    Investments::Income.income_types.keys.map do |key|
      [
        I18n.t(
          "activerecord.attributes.investments/income.income_types.#{key}",
          default: key.humanize
        ),
        key
      ]
    end
  end

  def permitted_income_type(value)
    return if value.blank?
    return value if Investments::Income.income_types.key?(value)

    nil
  end

  def permitted_asset(value)
    return if value.blank?
    return value if Investments::Asset.exists?(id: value)

    nil
  end

  def permitted_portifolio(value)
    return if value.blank?
    return value if Investments::Portfolio.where(user: current_user).exists?(id: value)
    nil
  end

  def permitted_income_period(value)
    %w[year 30d all].include?(value) ? value : "year"
  end

  def income_period_start(period)
    return 29.days.ago.to_date if period == "30d"
    return Date.current.beginning_of_year if period == "year"

    nil
  end

  def permitted_income_chart(value)
    %w[bar line].include?(value) ? value : "bar"
  end
end
