require "rails_helper"

RSpec.describe "Investments::TransactionImports", type: :request do
  let(:user) do
    User.create!(name: "B3 Import User", email: "b3-import@example.com", password: "password123")
  end

  let!(:portfolio) do
    Investments::Portfolio.create!(name: "B3 Portfolio", user: user)
  end

  let!(:asset) do
    Investments::Asset.create!(name: "Banco do Brasil", symbol: "BBAS3", category: :stock, currency: "BRL")
  end

  before { sign_in user }

  def xlsx
    rows = [
      ["Data do Negócio", "Tipo de Movimentação", "Código de Negociação", "Quantidade", "Preço", "Valor", "Instituição"],
      ["28/10/2026", "Compra", "BBAS3F", "10", "25,50", "255,00", "XP"],
      ["28/10/2026", "Transferência", "VALE3", "2", "60,00", "120,00", "BTG"]
    ]
    worksheet = rows.each_with_index.map do |values, row_index|
      cells = values.each_with_index.map do |value, column_index|
        column = ("A".ord + column_index).chr
        escaped = CGI.escapeHTML(value)
        "<c r=\"#{column}#{row_index + 1}\" t=\"inlineStr\"><is><t>#{escaped}</t></is></c>"
      end.join
      "<row r=\"#{row_index + 1}\">#{cells}</row>"
    end.join
    xml = "<?xml version=\"1.0\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>#{worksheet}</sheetData></worksheet>"
    buffer = Zip::OutputStream.write_buffer do |zip|
      zip.put_next_entry("xl/worksheets/sheet1.xml")
      zip.write(xml)
    end
    buffer.string
  end

  def upload
    tempfile = Tempfile.new(["b3-negociacao", ".xlsx"])
    tempfile.binmode
    tempfile.write(xlsx)
    tempfile.rewind
    Rack::Test::UploadedFile.new(tempfile.path, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", false)
  end

  it "renders the upload page for the selected portfolio" do
    get investments_portfolio_transaction_import_path(portfolio)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Carregar negociação B3 em B3 Portfolio")
  end

  it "creates a review draft without creating investment transactions" do
    file = upload

    expect do
      post investments_portfolio_transaction_import_create_path(portfolio), params: { transaction_import: { file: file } }, as: :multipart
    end.to change(Investments::TransactionImport, :count).by(1)
      .and change(Investments::Transaction, :count).by(0)

    transaction_import = Investments::TransactionImport.last
    expect(response).to redirect_to(investments_portfolio_transaction_import_preview_path(portfolio, transaction_import))
    expect(transaction_import.rows.first).to include("symbol" => "BBAS3", "asset_id" => asset.id, "selected" => true)
    expect(transaction_import.rows.second).to include("status" => "unsupported", "selected" => false)
  ensure
    file&.tempfile&.close!
  end

  it "renders the parsed movements and unsupported rows for review" do
    file = upload
    post investments_portfolio_transaction_import_create_path(portfolio), params: { transaction_import: { file: file } }, as: :multipart
    transaction_import = Investments::TransactionImport.last

    get investments_portfolio_transaction_import_preview_path(portfolio, transaction_import)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("BBAS3F", "BBAS3", "Compra", "Quantidade", "Preço", "Valor", "Fora do escopo", "Transferência")
    expect(response.body).to include("Válidas / Com erro", "Possíveis duplicadas / Confirmadas")
    expect(response.body).to include("BBAS3 - Banco do Brasil")
    expect(response.body).to include('data-modal-target="b3-asset-edit-2"', "Alterar ativo")
    expect(response.body).to include("data-searchable-select", "Busque para selecionar")
    expect(response.body.scan('name="row_assets[2]"').size).to eq(1)
    expect(response.body).not_to include(">buy<")
  ensure
    file&.tempfile&.close!
  end

  it "saves row exclusions without creating transactions" do
    file = upload
    post investments_portfolio_transaction_import_create_path(portfolio), params: { transaction_import: { file: file } }, as: :multipart
    transaction_import = Investments::TransactionImport.last

    patch investments_portfolio_transaction_import_update_path(portfolio, transaction_import), params: {
      selected_lines: []
    }

    expect(response).to redirect_to(investments_portfolio_transaction_import_preview_path(portfolio, transaction_import))
    expect(transaction_import.reload.rows.first["selected"]).to be(false)
    expect(transaction_import.reload.summary["excluded"]).to eq(1)
    expect(Investments::Transaction.count).to eq(0)
  ensure
    file&.tempfile&.close!
  end

  it "allows changing the default portfolio for a selected row" do
    other_portfolio = Investments::Portfolio.create!(name: "Secondary Portfolio", user: user)
    file = upload
    post investments_portfolio_transaction_import_create_path(portfolio), params: { transaction_import: { file: file } }, as: :multipart
    transaction_import = Investments::TransactionImport.last

    patch investments_portfolio_transaction_import_update_path(portfolio, transaction_import), params: {
      selected_lines: ["2"],
      row_portfolios: { "2" => other_portfolio.id.to_s }
    }

    expect(response).to redirect_to(investments_portfolio_transaction_import_preview_path(portfolio, transaction_import))
    expect(transaction_import.reload.rows.first["portfolio_id"]).to eq(other_portfolio.id)
  ensure
    file&.tempfile&.close!
  end

  it "cancels a pending import without deleting its draft" do
    transaction_import = portfolio.transaction_imports.create!(original_filename: "negociacao.xlsx", rows: [], summary: {}, expires_at: 1.hour.from_now)

    expect do
      delete investments_portfolio_transaction_import_cancel_path(portfolio, transaction_import)
    end.not_to change(Investments::TransactionImport, :count)

    expect(response).to redirect_to(investments_portfolio_path(portfolio))
    expect(transaction_import.reload.status).to eq("cancelled")
  end

  it "confirms selected rows atomically and creates investment transactions" do
    file = upload
    post investments_portfolio_transaction_import_create_path(portfolio), params: { transaction_import: { file: file } }, as: :multipart
    transaction_import = Investments::TransactionImport.last

    expect do
      post investments_portfolio_transaction_import_confirm_path(portfolio, transaction_import), params: {
        selected_lines: ["2"],
        row_portfolios: { "2" => portfolio.id.to_s },
        row_assets: { "2" => asset.id.to_s }
      }
    end.to change(Investments::Transaction, :count).by(1)

    expect(response).to redirect_to(investments_portfolio_path(portfolio))
    expect(transaction_import.reload.status).to eq("completed")
    expect(Investments::Transaction.last).to have_attributes(
      portfolio: portfolio,
      asset: asset,
      transaction_type: "buy",
      quantity: BigDecimal("10"),
      price: BigDecimal("25.50")
    )
  ensure
    file&.tempfile&.close!
  end

  it "marks an already imported negotiation as a confirmed duplicate" do
    Investments::Transaction.create!(
      portfolio: portfolio,
      asset: asset,
      transaction_type: :buy,
      quantity: 10,
      price: 25.50,
      fees: 0,
      date: Date.new(2026, 10, 28)
    )
    file = upload
    post investments_portfolio_transaction_import_create_path(portfolio), params: { transaction_import: { file: file } }, as: :multipart
    transaction_import = Investments::TransactionImport.last

    patch investments_portfolio_transaction_import_update_path(portfolio, transaction_import), params: {
      selected_lines: ["2"],
      row_portfolios: { "2" => portfolio.id.to_s },
      row_assets: { "2" => asset.id.to_s }
    }

    expect(response).to redirect_to(investments_portfolio_transaction_import_preview_path(portfolio, transaction_import))
    expect(transaction_import.reload.rows.first).to include(
      "duplicate_type" => "confirmed",
      "selected" => false
    )
    expect(transaction_import.summary["confirmed_duplicate"]).to eq(1)
  ensure
    file&.tempfile&.close!
  end

  it "does not expose another user's import" do
    other_user = User.create!(name: "Other", email: "other-b3@example.com", password: "password123")
    other_portfolio = Investments::Portfolio.create!(name: "Other Portfolio", user: other_user)
    transaction_import = other_portfolio.transaction_imports.create!(original_filename: "negociacao.xlsx", rows: [], summary: {})

    get investments_portfolio_transaction_import_preview_path(portfolio, transaction_import)

    expect(response).to redirect_to(investments_portfolios_path)
  end
end
