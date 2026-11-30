# Issue 29 — Pagination refactor

## Objective

Centralize the offset-based pagination rules used by the account and investment screens so views only render pagination controls and do not calculate offsets or page numbers.

## Technical strategy

- Use the shared `Pagination` service for page boundaries, offsets, navigation state, and collection slicing.
- Use the shared pagination partial for consistent controls.
- Preserve the existing query parameters: `set`, `history_set`, and `income_history_set`.
- Preserve filters, income tabs, independent histories, and anchors used to return to the paginated section after reload.
- Keep pagination scoped to the already authorized relations supplied by each controller.

## Impact

- No database or migration changes.
- No new dependency.
- Existing pagination URLs remain compatible.
- Query performance remains based on `count`, `limit`, and `offset`; no broad unscoped query is introduced.

## Validation

- Request specs cover the existing transaction, asset, income, investment transaction, and portfolio asset flows.
- Unit specs cover valid and invalid offsets, navigation boundaries, Active Record relations, and in-memory income groups.
