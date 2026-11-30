class Pagination
  attr_reader :offset, :per_page, :total_count, :param

  def initialize(offset:, per_page:, total_count:, param: :set)
    @per_page = per_page.to_i.positive? ? per_page.to_i : 1
    @total_count = total_count.to_i
    @param = param.to_s
    requested_offset = offset.to_i

    # Keep invalid offsets from producing an empty page while preserving the
    # existing offset-based URLs used by the application.
    @offset = requested_offset >= 0 && requested_offset % @per_page == 0 ? requested_offset : 0
  end

  def apply(collection)
    return collection.limit(per_page).offset(offset) if collection.respond_to?(:limit)

    collection.slice(offset, per_page) || []
  end

  def current_page
    (offset / per_page) + 1
  end

  def previous_offset
    offset - per_page
  end

  def next_offset
    offset + per_page
  end

  def previous_page?
    offset.positive?
  end

  def next_page?
    next_offset < total_count
  end

  def visible?
    total_count > per_page
  end
end
