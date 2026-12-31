# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo.JdbcTest do
  use ExUnit.Case, async: true

  import SdmapJavaIo.TestHelper

  alias SdmapJavaIo.Jdbc
  alias SdmapSdk.Element
  alias SdmapSpec.Contract

  setup_all do
    input = input()
    assert Jdbc.applies?(input)
    {:ok, c} = Jdbc.analyze(input)
    %{input: input, c: c}
  end

  # The tables of a method of the ledger: type, table and attributes.
  defp uses(%{input: input, c: c}, method) do
    by_id = Map.new(input.elements ++ c.elements, &{&1.id, &1})

    for l <- c.links,
        by_id[l.from].key =~ "OrderLedger##{method}(",
        do: {l.type, by_id[l.to].attributes["contract"]["address"], l.attributes}
  end

  defp tables(context, method),
    do: context |> uses(method) |> Enum.map(&{elem(&1, 0), elem(&1, 1)}) |> Enum.sort()

  # The method that a link's nodes name.
  defp called(%{input: input}, method, node) do
    m = Enum.find(input.elements, &(&1.key =~ "OrderLedger##{method}("))
    m.attributes["control_flow"]["nodes"] |> Enum.at(node) |> Map.fetch!("method")
  end

  test "SQL handed on is sure only if every way executes it", %{input: input, c: c} do
    assert handed(input, c, "HandedStatements") == %{
             {"writes", "sure"} => nil,
             {"writes", "both"} => nil,
             {"writes", "possible"} => "possible",
             {"writes", "caught"} => "possible"
           }
  end

  test "a prepared statement uses its tables where it is executed", context do
    assert [{"writes", "ledger", %{"nodes" => [node]} = attributes}] =
             uses(context, "add")

    assert called(context, "add", node) == "java.sql.PreparedStatement#executeUpdate()I"
    assert Map.keys(attributes) -- ["lines", "nodes"] == []

    # `forgotten` prepares the statement that `forget` executes.
    assert tables(context, "forgotten") == []
    assert tables(context, "forget") == [{"writes", "forgotten"}]
    assert tables(context, "prepareOnly") == []
  end

  test "what the code rolls back, or an exception before it commits, may not be stored",
       context do
    # What `add` does with its connection before (at 4) and after (at 6) it writes. It closes
    # the connection and throws again what is thrown on the way.
    persists = fn steps ->
      elements =
        for %{key: key} = e <- context.input.elements do
          if key =~ "OrderLedger#add(" and is_map_key(e.attributes, "control_flow"),
            do: update_in(e.attributes["control_flow"]["nodes"], &on_connection(&1, steps)),
            else: e
        end

      {:ok, c} = Jdbc.analyze(%{context.input | elements: elements})
      [{"writes", "ledger", attributes}] = uses(%{context | c: c}, "add")
      attributes["persists"]
    end

    assert persists.(%{}) == nil
    assert persists.(%{6 => "rollback()V"}) == "possible"
    assert persists.(%{4 => "setAutoCommit(Z)V", 6 => "commit()V"}) == "unless_error"
    assert persists.(%{4 => "setAutoCommit(Z)V", 6 => "rollback()V"}) == "possible"
    # The connection commits each statement itself until `setAutoCommit`.
    assert persists.(%{6 => "setAutoCommit(Z)V"}) == nil
  end

  defp on_connection(nodes, steps) do
    for {node, i} <- Enum.with_index(nodes) do
      case steps do
        %{^i => method} ->
          Map.merge(node, %{"method" => "java.sql.Connection##{method}", "arguments" => ["0"]})

        _ ->
          node
      end
    end
  end

  test "a statement that other code gets may be executed there", context do
    assert [{"writes", "outbox", %{"runs" => "possible", "nodes" => [node]}}] =
             uses(context, "handOver")

    assert called(context, "handOver", node) =~ "java.sql.Connection#prepareStatement("
  end

  test "a statement uses the tables of the text that it executes", context do
    assert tables(context, "count") == [{"reads", "ledger"}]
    assert tables(context, "setUp") == []
  end

  test "a batch runs with executeBatch, all of it", context do
    assert [{"writes", "archive.ledger", %{"nodes" => [node]}}] = uses(context, "removeAll")
    assert called(context, "removeAll", node) == "java.sql.PreparedStatement#executeBatch()[I"

    assert [{"writes", _, %{"nodes" => [n]} = a}, {"writes", _, %{"nodes" => [n]} = b}] =
             uses(context, "clear")

    assert called(context, "clear", n) == "java.sql.Statement#executeBatch()[I"
    assert tables(context, "clear") == [{"writes", "ledger"}, {"writes", "ledger_line"}]
    refute Map.has_key?(a, "runs") or Map.has_key?(b, "runs")
  end

  test "of two statements that may be executed, each is possible", context do
    assert tables(context, "close") == [{"writes", "ledger"}, {"writes", "reminder"}]

    # `made_at` names the call that prepares each.
    assert [%{"texts" => [0], "made_at" => [_]}, %{"texts" => [1], "made_at" => [_]}] =
             for(
               {_, _, %{"runs" => "possible", "choices" => [c]}} <- uses(context, "close"),
               do: c
             )
             |> Enum.sort_by(& &1["texts"])
  end

  test "SQL that a caller passes is the caller's", context do
    assert tables(context, "book") == [{"writes", "booking"}]
    assert tables(context, "update") == []
  end

  test "what is not known gives a warning", context do
    # The table that is read is known, the one that is written is not.
    assert tables(context, "move") == [{"reads", "ledger"}]

    warnings =
      for d <- context.c.diagnostics, d.code == :unresolved_sql do
        [_, method, why] = Regex.run(~r/#(\w+)\(.* \(line \d+\): (.*)/, d.message)
        {method, why}
      end

    assert warnings == [
             {"closeYear", "a CallableStatement calls a routine, whose tables are not followed"},
             {"move", "the SQL, or the table in it, is known only at run time"},
             # A method reference, `connection::prepareStatement`.
             {"prepareLater", "the SQL, or the table in it, is known only at run time"},
             {"run", "the SQL of the statement is not known, because it is prepared elsewhere"}
           ]
  end

  test "tables of the map are used, others added, and unclear names left out", context do
    app = Enum.find(context.input.elements, &(&1.type == "artifact"))
    ns = SdmapSql.namespace(app)

    [ledger, old, new] =
      for address <- ["shop.ledger", "a.booking", "b.booking"] do
        Element.new("dataset", "app", Contract.key("sql", ns, address),
          name: "table",
          attributes: %{
            "contract" => Contract.attribute("data", "sql", ns, address),
            "shape" => "table"
          }
        )
      end

    input = update_in(context.input, [Access.key(:elements)], &(&1 ++ [ledger, old, new]))
    {:ok, c} = Jdbc.analyze(input)

    # `archive.ledger` is another table.
    addresses = for e <- c.elements, do: e.attributes["contract"]["address"]

    assert addresses |> Enum.reject(&(&1 =~ "handed")) |> Enum.sort() ==
             ["archive.ledger", "forgotten", "ledger_line", "outbox", "reminder"]

    assert Enum.all?(c.elements, &(&1.attributes["known_from"] == "sql"))
    assert tables(%{input: input, c: c}, "add") == [{"writes", "shop.ledger"}]
    assert tables(%{input: input, c: c}, "book") == []
    assert [%{message: message}] = Enum.filter(c.diagnostics, &(&1.code == :ambiguous_table))
    assert message =~ "OrderLedger#book"
  end

  test "the same input gives the same result in any order", %{input: input, c: c} do
    shuffled = %{input | elements: Enum.reverse(input.elements), links: Enum.reverse(input.links)}
    assert Jdbc.analyze(shuffled) == {:ok, c}
  end

  test "takes no options" do
    assert Jdbc.validate_options(%{}) == :ok
    assert {:error, [{"/x", _}]} = Jdbc.validate_options(%{"x" => 1})
  end
end
