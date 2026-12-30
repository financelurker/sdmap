# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.StoredChangesAcrossJarsTest do
  use ExUnit.Case, async: false

  import SdmapSpring.TestHelper, only: [callbacks_app: 0]

  alias SdmapSdk.Element
  alias SdmapSpring.{Analyzer, Java, Transactions, Unsaved}

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  @stored ~w(Order OrderLine Customer Stamped OrderRepository ArchiveRepository)

  # The callbacks app with its entities and repositories in a JAR of their own
  # that it bundles.
  defp split do
    input = callbacks_app()
    app = Enum.find(input.elements, &(&1.type == "artifact"))
    named = %{"group" => "io.sdmap", "artifact" => "core", "version" => "1"}
    core = Element.new("artifact", "core", "artifact", name: "core", attributes: named)

    # The app bundles it, so what the app switches on holds for it.
    bundled =
      Element.new("library", "app", "pkg:maven/io.sdmap/core@1",
        name: "core",
        parent: app.id,
        attributes: named
      )

    moved = for name <- @stored, do: "io.sdmap.cb." <> name

    elements =
      for e <- input.elements do
        cond do
          e.type == "unit" and e.key in moved -> %{e | source: "core", parent: core.id}
          e.key |> String.split("#") |> hd() |> Kernel.in(moved) -> %{e | source: "core"}
          true -> e
        end
      end

    with_jars(%{input | elements: [core, bundled | elements]}, ["core"])
  end

  # The input with more JARs, whose files have nothing for the analyzer.
  defp with_jars(input, ids) do
    {:ok, {_name, empty}} = :zip.create(~c"empty.jar", [{~c"a.txt", "a"}], [:memory])
    [app] = input.sources

    read = fn
      "app", item -> input.read.("app", item)
      _id, "artifact" -> {:ok, empty}
    end

    %{input | sources: [app | for(id <- ids, do: %{app | id: id})], read: read}
  end

  defp deferred(input) do
    {:ok, contribution} = Analyzer.analyze(input)
    keys = Map.new(input.elements ++ contribution.elements, &{&1.id, {&1.source, &1.key}})

    for %{type: "writes", attributes: %{"deferred" => "transaction"} = a} = l <-
          contribution.links,
        {source, key} = keys[l.from],
        into: %{},
        do: {{source, key, l.to}, a}
  end

  test "a change of an object that another JAR has and loads is written, too" do
    whole = deferred(callbacks_app())
    assert map_size(whole) == 21
    assert deferred(split()) == whole
  end

  test "artifacts with different classes of one name are read alone, the others together" do
    artifact = &%Element{Element.new("artifact", &1, "artifact", name: &1) | id: &1}
    unit = &%Element{Element.new("unit", &1, &2, name: &2) | parent: &1}
    other = %{unit.("d", "x.C") | attributes: %{"kind" => "interface"}}
    # `a` and `b` have copies of one class.
    elements = [unit.("a", "x.A"), unit.("b", "x.A"), unit.("c", "x.C"), other]
    artifacts = Enum.map(~w(d c b a), artifact)

    ids =
      for group <- Java.together(artifacts, artifacts ++ elements), do: Enum.map(group, & &1.id)

    assert ids == [["a", "b"], ["c"], ["d"]]
  end

  test "more JARs do not repeat what is read of all methods" do
    calls = fn n ->
      ids = for i <- 1..n, do: "small#{i}"
      input = with_jars(callbacks_app(), ids)
      artifacts = for id <- ids, do: Element.new("artifact", id, "artifact", name: id)
      input = %{input | elements: artifacts ++ input.elements}

      SdmapTest.CallCount.total([Transactions, Unsaved, SdmapJavaFlow.Changes], fn ->
        assert map_size(deferred(input)) == 21
      end)
    end

    assert calls.(8) / calls.(4) < 1.1
  end
end
