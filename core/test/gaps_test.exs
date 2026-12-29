# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapCore.GapsTest do
  # Counts the calls of the functions of a module, in every process.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapCore.{Gaps, Query}
  alias SdmapCore.Query.Index
  alias SdmapSdk.{Diagnostic, Element, Link}

  defp warning(message, location), do: Diagnostic.warning(:unresolved_sql, message, location)

  defp app(classes \\ 2) do
    artifact = Element.new("artifact", "app", "app.jar")

    units =
      for i <- 1..classes do
        unit = Element.new("unit", "app", "o.C#{i}", parent: artifact.id, name: "C#{i}")
        run = Element.new("function", "app", "o.C#{i}#run()V", parent: unit.id, name: "run()")
        [unit, run]
      end

    [artifact | Enum.concat(units)]
  end

  defp gaps(elements),
    do: for(%{attributes: %{"diagnostics" => d}} = e <- elements, into: %{}, do: {e.key, d})

  test "a diagnostic goes to the element that it names, else to the artifact of its source" do
    [_, unit | _] = app = app()

    found = [
      {warning("o.C1#run()V (line 7): the SQL is not known", %{
         "source" => "app",
         "method" => "o.C1#run()V"
       }), "java_jdbc"},
      {warning("a field", %{"element" => unit.id}), "jpa"},
      {warning("by key", %{"source" => "app", "class" => "o.C2"}), "jpa"},
      {warning("a file", %{"source" => "app", "entry" => "a.xml"}), "spring"},
      {warning("unknown method", %{"source" => "app", "method" => "o.Gone#x()V"}), "spring"},
      {warning("of the run", %{"analyzer" => "x"}), "x"}
    ]

    assert %{
             "o.C1#run()V" => [%{"line" => 7, "detail" => "the SQL is not known"} = entry],
             "o.C1" => [%{"detail" => "a field"}],
             "o.C2" => [%{"detail" => "by key"}],
             "app.jar" => [%{"detail" => "unknown method"}, %{"path" => "a.xml"}]
           } = gaps = gaps(Gaps.put(app, found))

    assert map_size(gaps) == 4
    assert entry["code"] == "unresolved_sql" and entry["analyzer"] == "java_jdbc"
    assert Gaps.put(app, []) == app
  end

  test "a text that may hold a secret is left out, the diagnostic stays" do
    [artifact | _] = app = app()

    for {text, secret?} <- [
          {~S|connect(password, "hunter2") is computed|, true},
          {"db.password=hunter2 is not read", true},
          {"jdbc:x://me:hunter2@host/db is not known", true},
          {~S|the pointcut "execution(* o.*.*(..))" is unknown|, false},
          {"the token of a call is not known", false}
        ] do
      [%{attributes: %{"diagnostics" => [entry]}} | _] =
        Gaps.put(app, [{warning(text, %{"element" => artifact.id}), "x"}])

      assert entry["detail"] == if(secret?, do: nil, else: text)
      assert entry["code"] == "unresolved_sql"
    end
  end

  property "the order of the diagnostics does not matter" do
    app = app()
    targets = Enum.map(app, & &1.id)

    found =
      gen all(places <- list_of({member_of(targets), member_of(~w(a b c))}, max_length: 8)) do
        for {id, text} <- places, do: {warning(text, %{"element" => id}), "x"}
      end

    check all(found <- found, shuffled <- shuffle(found)) do
      assert Gaps.put(app, found) == Gaps.put(app, shuffled)
    end
  end

  test "the work grows with the elements and the diagnostics" do
    [small, large] =
      for n <- [200, 400] do
        app = app(n)

        found =
          for i <- 1..n,
              do: {warning("x", %{"source" => "app", "method" => "o.C#{i}#run()V"}), "x"}

        SdmapTest.CallCount.total(Gaps, fn ->
          assert map_size(gaps(Gaps.put(app, found))) == n
        end)
      end

    assert large / small < 2.5
  end

  test "impact, chain and path name what is not known of the code that they go through" do
    [_, _c1, run1, c2, run2] = app = app()
    calls = [Link.new("calls", run1.id, run2.id, %{"lines" => [3]})]

    elements =
      Gaps.put(app, [
        {warning("of the class", %{"element" => c2.id}), "x"},
        {warning("of the method", %{"element" => run2.id}), "x"}
      ])

    keys = fn elements -> Enum.map(elements, & &1.key) end
    behind = ["o.C2", "o.C2#run()V"]

    assert {:ok, impact} = Query.impact(elements, calls, run1.key, [])
    assert keys.(impact.gaps) == behind
    assert {:ok, path} = Query.path(elements, calls, run1.key, run2.key, [])
    assert keys.(path.gaps) == behind
    assert keys.(Query.gaps(elements, calls, run1)) == behind

    # Upwards nothing is behind the caller, and an index says the same.
    assert {:ok, %{gaps: []}} = Query.impact(app, calls, run1.key, [])
    index = Index.new(elements, calls)
    assert {:ok, ^impact} = Query.impact(index, [], run1.key, [])
  end
end
