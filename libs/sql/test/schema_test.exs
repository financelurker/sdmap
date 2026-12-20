# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSql.SchemaTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSql.Schema

  doctest SdmapSql.Schema
  doctest SdmapSql

  @v1 """
  CREATE SCHEMA IF NOT EXISTS shop;
  CREATE TABLE shop.orders (
    id BIGSERIAL PRIMARY KEY,
    customer VARCHAR(80) NOT NULL,
    total NUMERIC(10, 2)
  );
  CREATE TABLE shop.audit (id BIGINT, note TEXT);
  CREATE TABLE tmp (x INT);
  """

  @v2 """
  ALTER TABLE shop.orders ADD COLUMN IF NOT EXISTS status VARCHAR(16) DEFAULT 'new',
    DROP COLUMN total;
  ALTER TABLE ONLY shop.orders RENAME COLUMN customer TO customer_name;
  ALTER TABLE shop.audit RENAME TO order_audit;
  ALTER TABLE unknown ADD COLUMN y INT;
  DROP TABLE IF EXISTS tmp;

  CREATE OR REPLACE FUNCTION shop.place_order(p_customer TEXT) RETURNS BIGINT
  LANGUAGE plpgsql AS $body$
  DECLARE new_id BIGINT; -- a semicolon in the body
  BEGIN
    INSERT INTO shop.orders (customer_name) VALUES (p_customer) RETURNING id INTO new_id;
    INSERT INTO shop.order_audit (id, note) SELECT new_id, 'placed' FROM generate_series(1, 1);
    RETURN new_id;
  END;
  $body$;

  CREATE PROCEDURE shop.archive() LANGUAGE sql AS 'DELETE FROM shop.orders WHERE status = ''done''';

  CREATE FUNCTION shop.open_orders() RETURNS SETOF shop.orders AS $$
    SELECT o.* FROM shop.orders o JOIN shop.order_audit a ON a.id = o.id
    WHERE o.status IN (SELECT 'new')
  $$ LANGUAGE sql;

  CREATE FUNCTION shop.gone() RETURNS INT AS $$ SELECT 1 $$ LANGUAGE sql;
  DROP FUNCTION IF EXISTS shop.gone();
  """

  defp applied do
    Schema.new()
    |> Schema.apply(SdmapSql.statements(@v1), "V1__init.sql")
    |> Schema.apply(SdmapSql.statements(@v2), "V2__changes.sql")
  end

  test "applies created, altered, renamed and dropped tables in order" do
    tables = Map.new(Schema.tables(applied()))
    assert Map.keys(tables) == ["shop.order_audit", "shop.orders"]

    orders = tables["shop.orders"]

    assert orders.columns == [
             %{name: "id", type: "BIGSERIAL"},
             %{name: "customer_name", type: "VARCHAR(80)"},
             %{name: "status", type: "VARCHAR(16)"}
           ]

    assert orders.primary_key == ["id"]
    assert orders.files == ["V1__init.sql", "V2__changes.sql"]
    assert %{name: "order_audit", schema: "shop"} = tables["shop.order_audit"]
  end

  test "finds routines and the tables their bodies read and write" do
    routines = Map.new(Schema.routines(applied()))
    assert Map.keys(routines) == ["shop.archive", "shop.open_orders", "shop.place_order"]

    assert %{kind: :function, reads: [], writes: ["shop.order_audit", "shop.orders"]} =
             routines["shop.place_order"]

    assert %{kind: :procedure, reads: [], writes: ["shop.orders"]} = routines["shop.archive"]

    assert %{reads: ["shop.order_audit", "shop.orders"], writes: []} =
             routines["shop.open_orders"]
  end

  property "never raises on arbitrary input" do
    check all(text <- string(:printable, max_length: 200)) do
      assert is_list(SdmapSql.statements(text))
      assert is_list(SdmapSql.statements("CREATE FUNCTION f() AS $$" <> text))
    end
  end
end
