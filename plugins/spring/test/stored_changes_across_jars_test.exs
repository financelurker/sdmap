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
      for group <- Java.together(Enum.map(artifacts, &[&1]), artifacts ++ elements),
          do: Enum.map(group, & &1.id)

    assert ids == [["a", "b"], ["c"], ["d"]]
  end

  # How often the analysis of the callbacks app beside `n` JARs without classes
  # calls the functions of `modules`.
  defp calls(modules, n) do
    ids = for i <- 1..n, do: "small#{i}"
    input = with_jars(callbacks_app(), ids)
    artifacts = for id <- ids, do: Element.new("artifact", id, "artifact", name: id)
    input = %{input | elements: artifacts ++ input.elements}

    SdmapTest.CallCount.total(modules, fn -> assert map_size(deferred(input)) == 21 end)
  end

  test "more JARs do not repeat what is read of all methods" do
    modules = [Transactions, Unsaved, SdmapJavaFlow.Changes]
    assert calls(modules, 8) / calls(modules, 4) < 1.1
  end

  test "more JARs do not repeat the index of all classes" do
    modules = [SdmapJavaFlow.Types, SdmapJavaFlow.Constraints, SdmapSpring.Recovery]
    # Each process makes it once: so there are more JARs than processes.
    n = System.schedulers_online()
    assert calls(modules, 2 * n) / calls(modules, n) < 1.1
  end

  test "the index of a JAR prefers its own class to one of the same name" do
    artifact = &%Element{Element.new("artifact", &1, "artifact", name: &1) | id: &1}

    class = fn source, name, super ->
      e = Element.new("unit", source, name, name: name, parent: source)
      %{e | attributes: %{"kind" => "class", "super" => super, "major_version" => 61}}
    end

    artifacts = Enum.map(~w(a b c), artifact)
    elements = [class.("a", "x.A", "x.C"), class.("b", "x.A", nil), class.("c", "x.C", nil)]
    base = (artifacts ++ elements) |> Java.base(~w(a b c)) |> Java.described()

    seen =
      for artifact <- artifacts do
        java = Java.of(base, artifact)

        {java.types["x.A"].source, SdmapJavaFlow.Types.get(java.described, "x.A").supertypes,
         Enum.map(java.others, & &1.key)}
      end

    assert seen == [
             {"a", ["x.A", "x.C"], ["x.C"]},
             {"b", ["x.A"], ["x.C"]},
             {"a", ["x.A", "x.C"], ["x.A"]}
           ]
  end
end
