require "rails_helper"

RSpec.describe Investments::TransactionImports::B3XlsxParser do
  UploadedFile = Struct.new(:content, :original_filename) do
    def read
      content
    end
  end

  def xlsx(rows)
    worksheet = rows.each_with_index.map do |values, row_index|
      cells = values.each_with_index.filter_map do |value, column_index|
        next if value.nil?

        column = ("A".ord + column_index).chr
        if value.is_a?(Numeric)
          "<c r=\"#{column}#{row_index + 1}\"><v>#{value}</v></c>"
        else
          escaped = CGI.escapeHTML(value.to_s)
          "<c r=\"#{column}#{row_index + 1}\" t=\"inlineStr\"><is><t>#{escaped}</t></is></c>"
        end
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

  def parse(rows)
    described_class.call(file: UploadedFile.new(xlsx(rows), "negociacao.xlsx"))
  end

  it "parses supported B3 purchases and removes the fractional suffix" do
    result = parse([
      ["Data do Negócio", "Tipo de Movimentação", "Mercado", "Prazo/Vencimento", "Instituição", "Código de Negociação", "Quantidade", "Preço", "Valor"],
      ["28/10/2026", "Compra", "Vista", "", "XP", "BBAS3F", "10", "25,50", "255,00"]
    ])

    expect(result).to be_valid
    expect(result.valid_rows.first).to have_attributes(
      date: Date.new(2026, 10, 28),
      movement_type: "buy",
      source_symbol: "BBAS3F",
      symbol: "BBAS3",
      quantity: BigDecimal("10"),
      price: BigDecimal("25.50"),
      amount: BigDecimal("255.00"),
      institution: "XP"
    )
  end

  it "supports multiple negotiations and keeps optional fields" do
    result = parse([
      ["Data do Negócio", "Tipo de Movimentação", "Código de Negociação", "Quantidade", "Preço", "Valor", "Mercado", "Prazo/Vencimento", "Instituição"],
      ["28/10/2026", "Compra", "BBAS3F", "10", "25,50", "255,00", "Vista", "", "XP"],
      ["29/10/2026", "Venda", "VALE3", "2", "60,00", "120,00", "Vista", "", "BTG"]
    ])

    expect(result.valid_rows.map(&:symbol)).to eq(%w[BBAS3 VALE3])
    expect(result.valid_rows.map(&:movement_type)).to eq(%w[buy sell])
  end

  it "keeps unsupported movement types for manual review" do
    result = parse([
      ["Data do Negócio", "Tipo de Movimentação", "Código de Negociação", "Quantidade", "Preço", "Valor"],
      ["28/10/2026", "Transferência", "BBAS3", "10", "25,50", "255,00"]
    ])

    expect(result.unsupported_rows.first).to have_attributes(
      status: :unsupported,
      unsupported_reason: "Tipo de movimentação não suportado: Transferência."
    )
  end

  it "rejects fractional quantities" do
    result = parse([
      ["Data do Negócio", "Tipo de Movimentação", "Código de Negociação", "Quantidade", "Preço", "Valor"],
      ["28/10/2026", "Compra", "BBAS3", "10,5", "25,50", "267,75"]
    ])

    expect(result.invalid_rows.first.errors).to include("Quantidade deve ser um número inteiro.")
  end

  it "reports missing required columns before parsing rows" do
    result = parse([
      ["Data do Negócio", "Tipo de Movimentação", "Código de Negociação"],
      ["28/10/2026", "Compra", "BBAS3"]
    ])

    expect(result).not_to be_valid
    expect(result.errors.first).to include("quantity", "price", "amount")
  end
end
