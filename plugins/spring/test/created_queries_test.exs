# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.CreatedQueriesTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSpring.{Analyzer, Java, RepositoryBase}

  test "a query writes where it is executed, and not where it is only created" do
    input = callbacks_app()
    {:ok, contribution} = Analyzer.analyze(input)
    elements = Map.new(input.elements ++ contribution.elements, &{&1.id, &1})

    writes =
      for %{type: "writes", attributes: a} = link <- contribution.links,
          "io.sdmap.cb.Queries#" <> method <- [elements[link.from].key],
          do: {method |> String.split("(") |> hd(), elements[link.to].name, a["runs"]}

    # Not here: `neverExecuted`, `ignored` and `criteriaNeverExecuted`, which never
    # execute what they create, and `keep`, whose query `executeKept` executes.
    assert Enum.sort(writes) == [
             {"createdByHelper", "orders", nil},
             {"createdInTransaction", "orders", nil},
             {"criteria", "orders", nil},
             {"criteriaOfStore", "orders", nil},
             {"eachOfList", "orders", nil},
             {"executeKept", "orders", nil},
             {"executed", "orders", nil},
             # The condition is a branch of the method itself.
             {"executedIfOn", "orders", nil},
             {"handedOn", "orders", nil},
             # Which of the queries an object of `Held` has is not known.
             {"held", "orders", "possible"},
             {"heldForCustomers", "customer", "possible"},
             # Hibernate deletes what the customers have in their collections, too.
             {"heldForCustomers", "customer_tags", "possible"},
             # What comes back out of the map is not followed.
             {"lost", "orders", "possible"},
             {"maybeExecuted", "orders", "possible"},
             {"oneOfTwo", "customer", "possible"},
             {"oneOfTwo", "customer_tags", "possible"},
             {"oneOfTwo", "orders", "possible"},
             {"referred", "orders", nil}
           ]
  end

  test "the statements that a base class of repositories creates" do
    # A named query does not say here what it does. A statement counts where it is created,
    # also one that is executed under a condition or never.
    assert base_methods(callbacks_app()) == %{
             {"criteria", 0} => %{"writes" => []},
             {"executedIfOn", 0} => %{"writes" => []},
             {"neverExecuted", 0} => %{"writes" => []}
           }

    # Nor does a procedure (`routine`).
    assert %{{"archiveAll", 0} => %{"writes" => []}} = methods = base_methods(shop_with_tables())
    refute is_map_key(methods, {"routine", 0})
  end

  defp base_methods(input) do
    java = Java.of(Java.base(input.elements), Enum.find(input.elements, &(&1.type == "artifact")))
    {:ok, jar} = input.read.("app", "artifact")
    {:ok, files} = :zip.extract(jar, [:memory])

    read = fn class ->
      path = ~c"BOOT-INF/classes/#{String.replace(class.key, ".", "/")}.class"
      with {_, bytes} <- List.keyfind(files, path, 0, {:error, :missing}), do: {:ok, bytes}
    end

    # The first is the one that an annotation names, not a factory.
    [base | _] =
      Enum.sort_by(RepositoryBase.bases(java, read), &(&1.packages == ["io.sdmap.shop.label"]))

    base.methods
  end
end
