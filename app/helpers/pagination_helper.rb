module PaginationHelper
  def pagination_url(path, pagination, offset, anchor: nil, extra: {})
    query = request.query_parameters.merge(extra.stringify_keys)
    query[pagination.param] = offset
    url = "#{path}?#{query.to_query}"
    anchor.present? ? "#{url}##{anchor}" : url
  end
end
