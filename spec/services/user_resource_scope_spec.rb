require "rails_helper"

RSpec.describe UserResourceScope do
  let(:user) do
    User.create!(
      name: "Scoped User",
      email: "scoped-user@example.com",
      password: "password123"
    )
  end
  let(:other_user) do
    User.create!(
      name: "Other Scoped User",
      email: "other-scoped-user@example.com",
      password: "password123"
    )
  end
  let(:scope) { described_class.new(user) }

  it "returns only accounts and portfolios owned by the user" do
    account = Account.create!(user: user, name: "Principal", bank_institution: test_bank("Nubank"), initial_balance: 0)
    other_account = Account.create!(user: other_user, name: "Other", bank_institution: test_bank("Inter"), initial_balance: 0)
    portfolio = Investments::Portfolio.create!(user: user, name: "Principal")
    other_portfolio = Investments::Portfolio.create!(user: other_user, name: "Other")

    expect(scope.accounts).to include(account)
    expect(scope.accounts).not_to include(other_account)
    expect(scope.portfolios).to include(portfolio)
    expect(scope.portfolios).not_to include(other_portfolio)
  end

  it "resolves catalog assets with optional active filtering" do
    active_asset = Investments::Asset.create!(name: "Active", symbol: "ACTV3", category: :stock, currency: "BRL", active: true)
    inactive_asset = Investments::Asset.create!(name: "Inactive", symbol: "INAC3", category: :stock, currency: "BRL", active: false)

    expect(scope.asset(active_asset.id, active_only: true)).to eq(active_asset)
    expect(scope.asset(inactive_asset.id, active_only: true)).to be_nil
    expect(scope.asset(inactive_asset.id)).to eq(inactive_asset)
  end

  it "resolves global and user-owned categories without exposing another user's category" do
    global_category = Category.create!(name: "Global", is_income: false, icon: "💳", color: "#64748b")
    user_category = Category.create!(user: user, name: "User", is_income: false, icon: "🛒", color: "#ff6600")
    other_category = Category.create!(user: other_user, name: "Other", is_income: false, icon: "🏠", color: "#0055aa")

    expect(scope.categories).to include(global_category, user_category)
    expect(scope.categories).not_to include(other_category)
    expect(scope.category(global_category.id)).to eq(global_category)
    expect(scope.category(other_category.id)).to be_nil
  end

  it "returns nil for an unknown resource and raises for required lookup" do
    expect(scope.account(-1)).to be_nil
    expect { scope.account!(-1) }.to raise_error(ActiveRecord::RecordNotFound)
    expect(scope.portfolio(-1)).to be_nil
    expect { scope.portfolio!(-1) }.to raise_error(ActiveRecord::RecordNotFound)
  end
end
