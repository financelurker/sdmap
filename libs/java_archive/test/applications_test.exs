# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.ApplicationsTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Applications
  alias SdmapSdk.{Diagnostic, Element, Enrichment, Link}

  defp artifact(source, layout \\ "jar"),
    do: Element.new("artifact", source, "artifact", attributes: %{"layout" => layout})

  defp groups(artifacts, applications) do
    applications = Map.new(applications, fn {a, hosts} -> {a, for(h <- hosts, do: {h, []})} end)
    for group <- Applications.groups(artifacts, applications), do: Enum.map(group, & &1.source)
  end

  test "a JAR belongs to the only application that bundles it" do
    artifacts = Enum.map(~w(app b a shared shop), &artifact/1)
    applications = [{"b", ["app"]}, {"a", ["app"]}, {"shared", ["app", "shop"]}]
    assert groups(artifacts, applications) == [~w(app a b), ~w(shared), ~w(shop)]
  end

  test "what an EAR or a bundled WAR holds is alone, and what no artifact bundles" do
    artifacts = [artifact("ear", "ear"), artifact("war", "war"), artifact("core")]
    applications = [{"war", ["ear"]}, {"core", ["war"]}]
    assert groups(artifacts, applications) == [~w(ear), ~w(war), ~w(core)]
    assert groups([artifact("core")], [{"core", ["gone"]}]) == [~w(core)]
  end

  # An application with a method of its own and one in the JAR `core`.
  defp group, do: [artifact("app"), artifact("core")]
  defp method(source), do: Element.new("function", source, "p.A#go()V")

  defp made(type, key, attributes \\ %{}),
    do: Element.new(type, "app", key, parent: hd(group()).id, attributes: attributes)

  defp settle(result, known \\ []) do
    own = [method("app"), method("core") | known]
    by_id = own |> Map.new(&{&1.id, &1}) |> Map.merge(Applications.known(group(), own))
    result = Map.merge(%{elements: [], links: [], enrichments: [], diagnostics: []}, result)
    Applications.settle(result, Applications.origins(result, group(), by_id), by_id)
  end

  test "an element moves to the JAR that declares or else uses it" do
    [served, asked, shared, bean] =
      for key <- ~w(served asked shared bean), do: made("operation", key)

    setup = made("component", "server", %{"setup" => %{"kind" => "server"}})
    core = method("core").id

    links = [
      Link.new("exposes", core, served.id),
      Link.new("requests", method("app").id, served.id),
      Link.new("requests", core, asked.id),
      Link.new("requests", core, shared.id),
      Link.new("requests", method("app").id, shared.id),
      Link.new("represents", bean.id, served.id),
      Link.new("represents", setup.id, core)
    ]

    result =
      settle(%{
        elements: [served, asked, shared, bean, setup],
        links: links,
        enrichments: [Enrichment.new(asked.id, attributes: %{"a" => 1})],
        diagnostics: [Diagnostic.warning(:a, "a", %{"source" => "app", "element" => asked.id})]
      })

    assert for(e <- result.elements, do: {e.key, e.source}) ==
             [{"served", "core"}, {"asked", "core"}, {"shared", "app"}] ++
               [{"bean", "core"}, {"server", "app"}]

    [_, asked | _] = result.elements
    assert asked.parent == artifact("core").id
    assert Enum.at(result.links, 2).to == asked.id
    assert [%{element: id}] = result.enrichments
    assert [%{location: %{"source" => "core", "element" => ^id}}] = result.diagnostics
    assert id == asked.id
  end

  test "what a bundled JAR already has is linked and not made again" do
    known = Element.new("operation", "core", "known")
    again = made("operation", "known")
    link = Link.new("requests", method("app").id, again.id)

    assert settle(%{links: [link]}, [known]).links == [%{link | to: known.id}]

    exposes = Link.new("exposes", method("core").id, again.id)
    result = settle(%{elements: [again], links: [exposes]}, [known])
    assert result.elements == []
    assert [%{to: to}] = result.links
    assert to == known.id
  end

  test "each artifact has its own setup and aspects" do
    own =
      for key <- ["setup", "aspects", "aspect spring transaction"],
          do: Element.new("component", "core", key)

    assert Applications.known(group(), own) == %{}
  end

  test "of an artifact alone nothing moves" do
    operation = made("operation", "a")

    result = %{
      elements: [operation],
      links: [Link.new("exposes", method("core").id, operation.id)]
    }

    assert Applications.origins(result, [artifact("app")], %{}) == %{}
    assert Applications.known([artifact("app")], [method("app")]) == %{}
    assert Applications.settle(result, %{}, %{}) == result
  end
end
