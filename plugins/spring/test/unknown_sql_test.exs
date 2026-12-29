# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.UnknownSqlTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSpring.Analyzer

  @open "the SQL, or the table in it, is known only at run time"

  test "a statement of which the code knows only a part gives what is known, and a warning" do
    input = callbacks_app()
    {:ok, contribution} = Analyzer.analyze(input)

    assert accesses(input, contribution, "OpenStatements") == %{
             "where" => ["order_log"],
             "join" => ["orders"],
             "schema" => ["order_log"],
             "nativeSchema" => ["order_log"],
             "prefix" => [{"order_log", "possible"}],
             "nativePrefix" => [{"order_log", "possible"}],
             "entityPart" => [{"customer", "possible"}]
           }

    # None for `where`, `schema`, `nativeSchema` and `callback`.
    assert warnings(contribution, "OpenStatements") == %{
             "table" => [@open],
             "join" => [@open],
             "whole" => [@open],
             "nativeTable" => [@open],
             "entity" => [@open],
             "prefix" => ["the table `{}log` is known only in part"],
             "nativePrefix" => ["the table `{}log` is known only in part"],
             "year" => ["the table `archive_{}` is known only in part"],
             "entityPart" => ["the table `Cust{}` is known only in part"]
           }

    # No table with a part of a name.
    refute Enum.any?(contribution.elements, &(&1.name =~ "{}"))

    shuffled = %{input | elements: Enum.reverse(input.elements), links: Enum.reverse(input.links)}
    assert Analyzer.analyze(shuffled) == {:ok, contribution}
  end

  test "so does the query of a repository of Spring Data JDBC" do
    query = fn sql ->
      elements =
        for e <- jdbc_app_elements() do
          if e.key =~ "OrderRepository#numbers",
            do: put_in(e.attributes["annotations"], [annotation(sql)]),
            else: e
        end

      input = jdbc_app(elements)
      {:ok, c} = Analyzer.analyze(input)

      {accesses(input, c, "OrderRepository")["numbers"],
       warnings(c, "OrderRepository")["numbers"]}
    end

    assert query.("select id from purchase") == {["purchase"], nil}
    assert query.("select id from purchase p, \#{#other} o") == {["purchase"], [@open]}

    assert query.("select id from pur${kind}") ==
             {[{"purchase", "possible"}], ["the table `pur{}` is known only in part"]}
  end

  defp annotation(sql),
    do: %{
      "type" => "org.springframework.data.jdbc.repository.query.Query",
      "values" => %{"value" => sql}
    }

  defp accesses(input, c, class) do
    names = Map.new(input.elements ++ c.elements, &{&1.id, &1})

    for l <- c.links,
        l.type in ["reads", "writes"],
        [_, method] <- [Regex.run(~r/\.#{class}#(\w+)/, names[l.from].key)] do
      name = names[l.to].name
      {method, if(l.attributes["runs"], do: {name, l.attributes["runs"]}, else: name)}
    end
    |> Enum.sort()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp warnings(c, class) do
    for %{code: :unresolved_sql, message: message} <- c.diagnostics,
        [_, method, why] <- [Regex.run(~r/\.#{class}#(\w+)\([^:]*: (.*)/, message)] do
      {method, why}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end
end
