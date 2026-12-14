-- SPDX-FileCopyrightText: 2026 financelurker
-- SPDX-License-Identifier: AGPL-3.0-only
CREATE OR REPLACE FUNCTION shop.open_orders() RETURNS SETOF shop.orders AS $$
  SELECT o.* FROM shop.orders o JOIN shop.order_audit a ON a.id = o.id
  WHERE o.status = 'new'
$$ LANGUAGE sql;
