require "rails_helper"

RSpec.describe Investments::TransactionImport, type: :model do
  let(:user) do
    User.create!(
      name: "Import User",
      email: "investment-import@example.com",
      password: "password123"
    )
  end

  let(:portfolio) do
    Investments::Portfolio.create!(user: user, name: "Import Portfolio")
  end

  subject(:transaction_import) do
    described_class.new(
      portfolio: portfolio,
      original_filename: "negociacao.xlsx"
    )
  end

  it "defaults to a pending import" do
    expect(transaction_import).to be_valid
    expect(transaction_import.status).to eq("pending")
    expect(transaction_import).to be_pending
  end

  it "supports the review lifecycle statuses" do
    expect(described_class::STATUSES).to contain_exactly("pending", "completed", "expired", "cancelled")
  end

  it "allows cancelling only pending imports" do
    expect(transaction_import).to be_cancelable

    transaction_import.status = "completed"

    expect(transaction_import).not_to be_cancelable
  end

  it "rejects an unknown status" do
    transaction_import.status = "processing"

    expect(transaction_import).not_to be_valid
  end

  it "requires a portfolio and filename" do
    transaction_import.portfolio = nil
    transaction_import.original_filename = nil

    expect(transaction_import).not_to be_valid
    expect(transaction_import.errors[:portfolio]).to include(I18n.t("activerecord.errors.messages.required"))
    expect(transaction_import.errors[:original_filename]).to include(I18n.t("activerecord.errors.messages.blank"))
  end
end
