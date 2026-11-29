module Investments
  class TransactionImportsController < ApplicationController
    before_action :set_portfolio
    before_action :set_transaction_import, only: %i[show update confirm cancel]
    before_action :load_portfolios, only: %i[new create show update confirm]
    before_action :load_assets, only: %i[new create show update confirm]

    def new
      @transaction_import = @portfolio.transaction_imports.new
    end

    def create
      file = params.dig(:transaction_import, :file)
      if file.blank?
        @transaction_import = @portfolio.transaction_imports.new
        @upload_error = "Selecione um arquivo XLSX."
        return render :new, status: :unprocessable_entity
      end

      result = TransactionImports::B3XlsxParser.call(file: file)
      if result.errors.any?
        @transaction_import = @portfolio.transaction_imports.new
        @upload_error = result.errors.to_sentence
        return render :new, status: :unprocessable_entity
      end

      @transaction_import = @portfolio.transaction_imports.new(
        original_filename: File.basename(file.original_filename.to_s),
        rows: result.rows.map { |row| serialize_row(row) },
        summary: summary_for(result.rows.map { |row| serialize_row(row) }),
        expires_at: 1.hour.from_now
      )

      if @transaction_import.save
        redirect_to investments_portfolio_transaction_import_preview_path(@portfolio, @transaction_import),
                    notice: "Arquivo carregado para revisão. Nenhuma movimentação foi criada."
      else
        @upload_error = @transaction_import.errors.full_messages.to_sentence
        render :new, status: :unprocessable_entity
      end
    end

    def show
    end

    def update
      if @transaction_import.pending?
        rows, errors = apply_review_changes
        return render_review_error(rows, errors) if errors.any?

        @transaction_import.update!(rows: rows, summary: summary_for(rows))
      end

      redirect_to investments_portfolio_transaction_import_preview_path(@portfolio, @transaction_import),
                  notice: "Revisão das movimentações atualizada."
    end

    def confirm
      if @transaction_import.pending? && review_changes_submitted?
        rows, errors = apply_review_changes
        return render_review_error(rows, errors) if errors.any?

        @transaction_import.update!(rows: rows, summary: summary_for(rows))
      end

      result = TransactionImports::Confirmer.call(transaction_import: @transaction_import, user: current_user)
      if result.success?
        redirect_to investments_portfolio_path(@portfolio), notice: result.message
      else
        redirect_to investments_portfolio_transaction_import_preview_path(@portfolio, @transaction_import), alert: result.message
      end
    end

    def cancel
      if @transaction_import.cancelable?
        @transaction_import.update!(status: "cancelled")
        redirect_to investments_portfolio_path(@portfolio), notice: "Importação cancelada."
      else
        redirect_to investments_portfolio_transaction_import_preview_path(@portfolio, @transaction_import),
                    alert: "Esta importação não pode mais ser cancelada."
      end
    end

    private

    def set_portfolio
      @portfolio = current_user.investment_portfolios.find(params[:portfolio_id])
    end

    def set_transaction_import
      @transaction_import = @portfolio.transaction_imports.find(params[:id])
    end

    def load_portfolios
      @portfolios = current_user.investment_portfolios.order(:name)
      @portfolios_by_id = @portfolios.index_by(&:id)
    end

    def load_assets
      @assets = Investments::Asset.where(active: true).order(:symbol)
      @assets_by_id = @assets.index_by(&:id)
      @assets_by_symbol = @assets.index_by { |asset| asset.symbol.to_s.upcase }
    end

    def selected_lines
      values = params[:selected_lines]
      values = values.to_unsafe_h.values if values.respond_to?(:to_unsafe_h)
      Array(values).map(&:to_s)
    end

    def portfolio_selections
      values = params[:row_portfolios]
      values.respond_to?(:permit) ? values.permit!.to_h.transform_keys(&:to_s) : {}
    end

    def asset_selections
      values = params[:row_assets]
      values.respond_to?(:permit) ? values.permit!.to_h.transform_keys(&:to_s) : {}
    end

    def apply_review_changes
      selected = selected_lines
      portfolios = portfolio_selections
      assets = asset_selections
      errors = []

      rows = @transaction_import.rows.map do |row|
        next row unless row["status"] == "valid"

        line = row["line_number"].to_s
        portfolio_id = portfolios[line].presence || row["portfolio_id"].presence || @portfolio.id
        asset_id = assets[line].presence || row["asset_id"].presence
        unless @portfolios_by_id.key?(portfolio_id.to_i)
          errors << "Selecione uma carteira válida para a linha #{line}."
          next row
        end

        if selected.include?(line) && !@assets_by_id.key?(asset_id.to_i)
          errors << "Selecione um ativo válido para a linha #{line}."
          next row
        end

        row.merge(
          "portfolio_id" => portfolio_id.to_i,
          "asset_id" => asset_id.presence&.to_i,
          "asset_symbol" => @assets_by_id[asset_id.to_i]&.symbol,
          "requires_review" => selected.include?(line) && asset_id.blank?,
          "selected" => selected.include?(line)
        )
      end

      rows = TransactionImports::DuplicateDetector.call(rows: rows)
      [rows, errors]
    end

    def serialize_row(row)
      asset = @assets_by_symbol[row.symbol.to_s.upcase]

      {
        "line_number" => row.line_number,
        "portfolio_id" => @portfolio.id,
        "date" => row.date&.iso8601,
        "movement_type" => row.movement_type,
        "market" => row.market,
        "maturity" => row.maturity,
        "institution" => row.institution,
        "source_symbol" => row.source_symbol,
        "symbol" => row.symbol,
        "asset_id" => asset&.id,
        "asset_symbol" => asset&.symbol,
        "quantity" => row.quantity&.to_s("F"),
        "price" => row.price&.to_s("F"),
        "amount" => row.amount&.to_s("F"),
        "status" => row.status.to_s,
        "errors" => row.errors,
        "unsupported_reason" => row.unsupported_reason,
        "duplicate_type" => nil,
        "duplicate_reason" => nil,
        "requires_review" => row.status == :valid && asset.nil?,
        "selected" => row.status == :valid && asset.present?
      }
    end

    def render_review_error(rows, errors)
      flash.now[:alert] = errors.to_sentence
      @transaction_import.rows = rows
      render :show, status: :unprocessable_entity
    end

    def review_changes_submitted?
      params[:selected_lines].present? || params[:row_assets].present? || params[:row_portfolios].present?
    end

    def summary_for(rows)
      rows.group_by { |row| row["status"] }.transform_values(&:size).merge(
        "selected" => rows.count { |row| row["selected"] },
        "excluded" => rows.count { |row| row["status"] == "valid" && row["selected"] == false },
        "unsupported" => rows.count { |row| row["status"] == "unsupported" },
        "possible_duplicate" => rows.count { |row| row["duplicate_type"] == "possible" },
        "confirmed_duplicate" => rows.count { |row| row["duplicate_type"] == "confirmed" }
      )
    end
  end
end
