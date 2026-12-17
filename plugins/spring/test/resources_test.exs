# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.ResourcesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmSpring.TestHelper

  alias SdmSdk.{Element, Link}
  alias SdmSpec.CanonicalJson
  alias SdmSpring.Analyzer

  @golden Path.expand("golden/file-app.jsonl", __DIR__)

  defp analyze(elements \\ file_app_elements()) do
    {:ok, c} = Analyzer.analyze(file_app(elements))
    c
  end

  # Each reads or writes link as {method name, type, target}: a resource
  # file by its name, a dataset by its name.
  defp uses(c) do
    names = Map.new(file_app_elements() ++ c.elements, &{&1.id, &1})

    for l <- c.links, l.type in ["reads", "writes", "reads_resource"], into: MapSet.new() do
      method = names[l.from].key |> String.split("#") |> List.last() |> String.split("(") |> hd()
      class = names[l.from].key |> String.split("#") |> hd() |> String.split(".") |> List.last()
      {class <> "#" <> method, l.type, names[l.to].name}
    end
  end

  setup_all do
    c = analyze()
    %{c: c, uses: uses(c)}
  end

  test "a classpath location reads the resource file of that name", %{uses: u} do
    assert {"Catalog#euroRates", "reads_resource", "rates/eur.csv"} in u
    assert {"Catalog#dollarRates", "reads_resource", "rates/usd.csv"} in u
    assert {"CatalogExport#template", "reads_resource", "catalog/template.txt"} in u
  end

  test "a pattern reads every resource file that matches", %{uses: u} do
    assert {"Catalog#allRates", "reads_resource", "rates/eur.csv"} in u
    assert {"Catalog#allRates", "reads_resource", "rates/usd.csv"} in u
  end

  test "a file location is a file contract, read or written", %{c: c, uses: u} do
    assert {"Catalog#overrides", "reads", "/etc/catalog/overrides.json"} in u
    assert {"CatalogExport#archive", "writes", "/data/catalog/archive.zip"} in u

    archive = Enum.find(c.elements, &(&1.name == "/data/catalog/archive.zip"))
    assert archive.type == "dataset"
    assert archive.layers == ["files"]

    assert archive.attributes["contract"] ==
             SdmSpec.Contract.attribute("data", "file", nil, "/data/catalog/archive.zip")

    link = Enum.find(c.links, &(&1.to == archive.id))
    assert link.attributes["heuristic"] == true
    assert [_line] = link.attributes["lines"]
  end

  test "other locations and resources whose location is not known are left out", %{uses: u} do
    refute Enum.any?(u, fn {method, _, _} -> method in ["Catalog#remote", "Catalog#any"] end)
  end

  test "JDK access is left to the java_io analyzer", %{uses: u} do
    refute Enum.any?(u, fn {method, _, _} ->
             method in ["Catalog#defaults", "Catalog#banner", "CatalogExport#export"]
           end)
  end

  defp canonical(c) do
    elements = c.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1)
    links = c.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)

    diagnostics =
      for d <- c.diagnostics,
          do: %{"code" => Atom.to_string(d.code), "message" => d.message}

    Enum.map_join(elements ++ links ++ diagnostics, &(CanonicalJson.encode!(&1) <> "\n"))
  end

  test "matches the golden file", %{c: c} do
    actual = canonical(c)
    if System.get_env("SDM_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDM_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  property "does not depend on the order of the elements" do
    elements = file_app_elements()
    expected = canonical(analyze(elements))

    check all(
            shuffled <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 3
          ) do
      assert canonical(analyze(shuffled)) == expected
    end
  end
end
