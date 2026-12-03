class UserResourceScope
  def initialize(user)
    @user = user
  end

  def accounts
    @user.accounts
  end

  def account(id)
    accounts.find_by(id: id)
  end

  def account!(id)
    accounts.find(id)
  end

  def portfolios
    @user.investment_portfolios
  end

  def portfolio(id)
    portfolios.find_by(id: id)
  end

  def portfolio!(id)
    portfolios.find(id)
  end

  # Assets are global catalog records; active_only is a business rule for
  # flows where inactive assets cannot be selected for a new operation.
  def assets(active_only: false)
    scope = Investments::Asset.all
    active_only ? scope.where(active: true) : scope
  end

  def asset(id, active_only: false)
    assets(active_only: active_only).find_by(id: id)
  end

  def categories
    Category.for_user(@user.id)
  end

  def category(id)
    categories.find_by(id: id)
  end
end
