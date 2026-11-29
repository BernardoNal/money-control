module Investments
  module TransactionImports
    class Confirmer
      Result = Struct.new(:success?, :message, :created_count, keyword_init: true)

      def self.call(transaction_import:, user:)
        new(transaction_import: transaction_import, user: user).call
      end

      def initialize(transaction_import:, user:)
        @transaction_import = transaction_import
        @user = user
      end

      def call
        return failure("Esta importação já foi confirmada.") unless transaction_import.pending?
        return expire_import if expired?

        rows = transaction_import.rows.select { |row| row["status"] == "valid" && row.fetch("selected", false) }
        return failure("Não há negociações válidas selecionadas para importar.") if rows.empty?
        return failure("Remova as duplicidades antes de confirmar a importação.") if rows.any? { |row| row["duplicate_type"].present? }

        portfolios = user.investment_portfolios.where(id: rows.filter_map { |row| row["portfolio_id"] }).index_by(&:id)
        return failure("Uma ou mais carteiras não pertencem ao usuário atual.") unless rows.all? { |row| portfolios.key?(row["portfolio_id"].to_i) }
        return failure("Todas as negociações selecionadas precisam de um ativo válido.") unless rows.all? { |row| row["asset_id"].present? }

        created_count = 0
        # The draft and all generated movements must change together so a
        # validation failure cannot leave a partially imported negotiation set.
        ActiveRecord::Base.transaction do
          rows.each do |row|
            Investments::Transaction.create!(transaction_attributes(row, portfolios.fetch(row["portfolio_id"].to_i)))
            created_count += 1
          end
          transaction_import.update!(status: "completed", completed_at: Time.current)
        end

        Result.new(success?: true, message: "Importação concluída com #{created_count} movimentação(ões).", created_count: created_count)
      rescue ActiveRecord::RecordInvalid => e
        failure("A importação não foi concluída: #{e.record.errors.full_messages.to_sentence}")
      end

      private

      attr_reader :transaction_import, :user

      def transaction_attributes(row, portfolio)
        {
          portfolio: portfolio,
          asset_id: row["asset_id"],
          transaction_type: row["movement_type"],
          quantity: row["quantity"],
          price: row["price"],
          fees: 0,
          date: row["date"],
          notes: notes_for(row)
        }
      end

      def notes_for(row)
        details = [
          "Importado da B3",
          "Arquivo: #{transaction_import.original_filename}",
          ("Instituição: #{row["institution"]}" if row["institution"].present?),
          ("Mercado: #{row["market"]}" if row["market"].present?),
          ("Vencimento: #{row["maturity"]}" if row["maturity"].present?)
        ].compact
        details.join(" | ")
      end

      def expired?
        transaction_import.expires_at.present? && transaction_import.expires_at <= Time.current
      end

      def expire_import
        transaction_import.update!(status: "expired")
        failure("Esta importação expirou. Envie o arquivo novamente.")
      end

      def failure(message)
        Result.new(success?: false, message: message, created_count: 0)
      end
    end
  end
end
