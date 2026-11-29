require "bigdecimal"
require "date"
require "rexml/document"
require "zip"

module Investments
  module TransactionImports
    class B3XlsxParser
      MAX_FILE_SIZE = 10.megabytes
      MAX_ROWS = 5_000
      EXCEL_EPOCH = Date.new(1899, 12, 30)

      REQUIRED_FIELDS = %i[date movement_type negotiation_code quantity price amount].freeze
      HEADER_ALIASES = {
        date: ["data_do_negocio", "data_negocio"],
        movement_type: ["tipo_de_movimentacao", "tipo_movimentacao"],
        market: ["mercado"],
        maturity: ["prazo_vencimento", "prazo_vencimento"],
        institution: ["instituicao"],
        negotiation_code: ["codigo_de_negociacao", "codigo_negociacao"],
        quantity: ["quantidade"],
        price: ["preco"],
        amount: ["valor"]
      }.freeze
      SUPPORTED_MOVEMENT_TYPES = {
        "compra" => "buy",
        "venda" => "sell"
      }.freeze

      NormalizedRow = Struct.new(
        :line_number,
        :date,
        :movement_type,
        :market,
        :maturity,
        :institution,
        :source_symbol,
        :symbol,
        :quantity,
        :price,
        :amount,
        :status,
        :errors,
        :unsupported_reason,
        keyword_init: true
      )

      Result = Struct.new(:rows, :errors, :headers, keyword_init: true) do
        def valid_rows
          rows.select { |row| row.status == :valid }
        end

        def invalid_rows
          rows.select { |row| row.status == :invalid }
        end

        def unsupported_rows
          rows.select { |row| row.status == :unsupported }
        end

        def valid?
          errors.empty? && rows.none? { |row| row.status == :invalid }
        end
      end

      def self.call(file:)
        new(file: file).call
      end

      def initialize(file:)
        @file = file
      end

      def call
        content = file.read
        return failure("O arquivo XLSX não pode exceder 10 MB.") if content.bytesize > MAX_FILE_SIZE

        result = nil
        Zip::File.open_buffer(content) do |workbook|
          shared_strings = parse_shared_strings(workbook)
          sheet_entry = negotiation_sheet(workbook, shared_strings)
          result = failure("A aba Negociação não foi encontrada no arquivo XLSX.") and next unless sheet_entry

          result = parse_data_rows(parse_sheet(sheet_entry.get_input_stream.read, shared_strings))
        end
        result
      rescue Zip::Error, REXML::ParseException => e
        failure("Arquivo XLSX inválido: #{e.message}")
      rescue ArgumentError, EncodingError => e
        failure("Não foi possível interpretar o arquivo XLSX: #{e.message}")
      end

      private

      attr_reader :file

      def failure(message)
        Result.new(rows: [], errors: [message], headers: [])
      end

      def parse_shared_strings(workbook)
        entry = workbook.find_entry("xl/sharedStrings.xml")
        return [] unless entry

        document = REXML::Document.new(entry.get_input_stream.read)
        document.get_elements("//*[local-name()='si']").map do |item|
          item.get_elements(".//*[local-name()='t']").map(&:text).join
        end
      end

      # Match the worksheet by its B3 headers so the parser is not coupled to
      # the workbook's internal sheet number or relationship ordering.
      def negotiation_sheet(workbook, shared_strings)
        workbook.entries.find do |entry|
          next false unless entry.name.match?(%r{\Axl/worksheets/sheet\d+\.xml\z})

          parse_sheet(entry.get_input_stream.read, shared_strings).any? do |row|
            normalize_headers(row[:cells]).key?(:negotiation_code)
          end
        end
      end

      def parse_sheet(xml, shared_strings)
        document = REXML::Document.new(xml)
        document.get_elements("//*[local-name()='row']").map do |row|
          cells = row.elements.to_a.select { |element| element.name == "c" }.each_with_object({}) do |cell, values|
            values[column_name(cell.attributes["r"])] = cell_value(cell, shared_strings)
          end
          { line_number: row.attributes["r"].to_i, cells: cells }
        end
      end

      def cell_value(cell, shared_strings)
        type = cell.attributes["t"]
        if type == "s"
          index = cell.elements["v"]&.text.to_i
          return shared_strings[index]
        end

        return cell.get_elements(".//*[local-name()='t']").map(&:text).join if type == "inlineStr"

        cell.elements["v"]&.text
      end

      def column_name(reference)
        reference.to_s[/[A-Z]+/]
      end

      def parse_data_rows(sheet_rows)
        header_row = sheet_rows.find { |row| normalize_headers(row[:cells]).key?(:negotiation_code) }
        return failure("Cabeçalho da aba Negociação não encontrado no arquivo XLSX.") unless header_row

        headers = normalize_headers(header_row[:cells])
        missing_fields = REQUIRED_FIELDS.reject { |field| headers.key?(field) }
        return Result.new(rows: [], errors: ["Campos obrigatórios ausentes: #{missing_fields.join(", ")}."] , headers: headers.keys) if missing_fields.any?

        rows = sheet_rows.drop_while { |row| row != header_row }.drop(1).filter_map do |row|
          next if normalize_headers(row[:cells]).key?(:negotiation_code)
          next if row[:cells].values.all? { |value| value.to_s.strip.blank? }

          build_row(row, headers)
        end

        return Result.new(rows: [], errors: ["O arquivo XLSX não pode exceder #{MAX_ROWS} negociações."], headers: headers.keys) if rows.size > MAX_ROWS

        Result.new(rows: rows, errors: [], headers: headers.keys)
      end

      def normalize_headers(cells)
        cells.each_with_object({}) do |(column, value), headers|
          normalized = normalize_header(value)
          field = HEADER_ALIASES.find { |_name, aliases| aliases.include?(normalized) }&.first
          headers[field] ||= column if field
        end
      end

      def build_row(row, headers)
        values = headers.transform_values { |column| row[:cells][column].to_s.strip }
        errors = []
        date = parse_date(values[:date], errors)
        quantity = parse_decimal(values[:quantity], errors, "Quantidade")
        errors << "Quantidade deve ser um número inteiro." if quantity && quantity.frac != 0
        price = parse_decimal(values[:price], errors, "Preço")
        amount = parse_decimal(values[:amount], errors, "Valor")
        movement_key = normalize_header(values[:movement_type])
        movement_type = SUPPORTED_MOVEMENT_TYPES[movement_key]
        source_symbol = values[:negotiation_code].presence
        symbol = normalize_symbol(source_symbol)

        unsupported_reason = if movement_type.nil? && values[:movement_type].present?
                               "Tipo de movimentação não suportado: #{values[:movement_type]}."
                             end

        NormalizedRow.new(
          line_number: row[:line_number],
          date: date,
          movement_type: movement_type,
          market: values[:market].presence,
          maturity: values[:maturity].presence,
          institution: values[:institution].presence,
          source_symbol: source_symbol,
          symbol: symbol,
          quantity: quantity,
          price: price,
          amount: amount,
          status: if errors.any?
                    :invalid
                  elsif unsupported_reason.present?
                    :unsupported
                  else
                    :valid
                  end,
          errors: errors,
          unsupported_reason: unsupported_reason
        )
      end

      def normalize_symbol(value)
        value.to_s.upcase.sub(/F\z/, "").presence
      end

      def parse_date(value, errors)
        return errors << "Data do negócio é obrigatória." && nil if value.blank?
        return EXCEL_EPOCH + value.to_f if value.to_s.match?(%r{\A\d+(\.\d+)?\z})

        ["%d/%m/%Y", "%Y-%m-%d", "%d-%m-%Y"].each do |format|
          return Date.strptime(value.to_s, format)
        rescue Date::Error
          next
        end

        errors << "Data do negócio inválida: #{value}."
        nil
      end

      def parse_decimal(value, errors, label)
        return errors << "#{label} é obrigatório." && nil if value.blank?

        normalized = value.to_s.strip.gsub(/R\$|\s/, "")
        normalized = if normalized.include?(",") && (!normalized.include?(".") || normalized.rindex(",") > normalized.rindex("."))
                       normalized.delete(".").tr(",", ".")
                     else
                       normalized.delete(",")
                     end
        BigDecimal(normalized)
      rescue ArgumentError
        errors << "#{label} inválido: #{value}."
        nil
      end

      def normalize_header(value)
        value.to_s.strip.downcase
          .unicode_normalize(:nfkd)
          .encode("ASCII", replace: "")
          .gsub(/[^a-z0-9]+/, "_")
          .sub(/\A_+|_+\z/, "")
      end
    end
  end
end
