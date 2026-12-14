-- SPDX-FileCopyrightText: 2026 financelurker
-- SPDX-License-Identifier: AGPL-3.0-only
-- Runs after V2: versions are compared as numbers, not as text.
ALTER TABLE shop.orders DROP COLUMN total;

CREATE OR REPLACE FUNCTION shop.place_order(p_customer TEXT) RETURNS BIGINT
LANGUAGE plpgsql AS $body$
DECLARE new_id BIGINT;
BEGIN
  INSERT INTO shop.orders (customer_name) VALUES (p_customer) RETURNING id INTO new_id;
  INSERT INTO shop.order_audit (id, note) VALUES (new_id, 'placed');
  RETURN new_id;
END;
$body$;

CREATE PROCEDURE shop.archive_orders() LANGUAGE sql AS $$
  DELETE FROM shop.orders WHERE status = 'done'
$$;
