module Investments
  module TransactionImports
    class DuplicateDetector
      def self.call(rows:)
        new(rows: rows).call
      end

      def initialize(rows:)
        @rows = rows
      end

      def call
        seen = {}

        rows.map do |row|
          next row unless row["status"] == "valid" && row["asset_id"].present?

          fingerprint = fingerprint_for(row)
          duplicate_type = seen.key?(fingerprint) ? "confirmed" : existing_duplicate_type(row)
          seen[fingerprint] = true
          next row unless duplicate_type

          row.merge(
            "duplicate_type" => duplicate_type,
            "duplicate_reason" => duplicate_reason(duplicate_type),
            "selected" => false
          )
        end
      end

      private

      attr_reader :rows

      def fingerprint_for(row)
        # This identity is intentionally based on the fields available in the
        # B3 report; no new metadata column is required on investment trades.
        [
          row["portfolio_id"],
          row["asset_id"],
          row["movement_type"],
          row["date"],
          row["quantity"],
          row["price"]
        ]
      end

      def existing_duplicate_type(row)
        relation = Investments::Transaction.where(
          portfolio_id: row["portfolio_id"],
          asset_id: row["asset_id"],
          transaction_type: row["movement_type"],
          date: row["date"]
        )
        return nil unless relation.exists?

        relation.where(quantity: row["quantity"], price: row["price"]).exists? ? "confirmed" : "possible"
      end

      def duplicate_reason(type)
        return "Repete uma negociação já existente ou repetida no arquivo." if type == "confirmed"

        "Tem a mesma carteira, ativo, tipo e data de outra negociação, mas quantidade ou preço diferente."
      end
    end
  end
end
