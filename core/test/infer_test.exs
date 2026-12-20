# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.InferTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapCore.TestHelper

  alias SdmapCore.{Config, Infer, Plugins}
  alias SdmapSdk.{Element, Link}

  @moduletag :tmp_dir

  defp build(dir, overrides) do
    File.mkdir_p!(dir)
    path = write_config(dir, overrides)
    {:ok, _} = SdmapCore.acquire(path, plugins(), now: now())
    SdmapCore.build(path, plugins())
  end

  defp classes(map), do: for(e <- map["elements"], e["type"] == "class", do: e["id"])

  test "without inferencers the map has no estimates", %{tmp_dir: dir} do
    {:ok, report} = build(dir, %{})
    refute Map.has_key?(report.map, "inferencers")
    refute Map.has_key?(report.map, "inferences")

    {:ok, disabled} =
      build(Path.join(dir, "disabled"), %{
        "inferencers" => [%{"type" => "pairs", "enabled" => false}]
      })

    assert disabled.map["inferencers"] == []
    assert disabled.map["inferences"] == []
    assert Map.drop(disabled.map, ["inferencers", "inferences"]) == report.map
  end

  test "listed inferencers add estimates apart from the facts, in order", %{tmp_dir: dir} do
    {:ok, plain} = build(Path.join(dir, "plain"), %{})

    {:ok, report} =
      build(dir, %{
        "inferencers" => [
          %{"type" => "summary"},
          %{"type" => "pairs", "options" => %{"value" => 83}}
        ]
      })

    map = report.map
    assert map["elements"] == plain.map["elements"]
    assert map["links"] == plain.map["links"]

    assert [
             %{"type" => "pairs", "status" => "ran"},
             %{"type" => "summary", "status" => "ran"}
           ] = map["inferencers"]

    classes = Enum.sort(classes(map))
    assert length(classes) == 3
    by_method = Enum.group_by(map["inferences"], & &1["method"])

    # pairs: three pairs and one family of the classes.
    assert [family] = for(i <- by_method["pairs"], i["kind"] == "family", do: i)
    assert family["elements"] == classes and family["value"] == 83
    assert length(by_method["pairs"]) == 4

    # Inferencers run by type, whatever their order in the configuration:
    # "summary" after "pairs", so it saw the four estimates of pairs.
    assert [%{"value" => 4}] = by_method["summary"]

    assert map["inferences"] == Enum.sort_by(map["inferences"], & &1["id"])
    assert SdmapSpec.validate(:map, map) == :ok

    assert Enum.any?(
             report.diagnostics,
             &(&1.code == :note and &1.location["inferencer"] == "pairs")
           )
  end

  test "estimates come from the map cache with the analysis, and change with the options", %{
    tmp_dir: dir
  } do
    overrides = %{"inferencers" => [%{"type" => "pairs", "options" => %{"value" => 61}}]}
    {:ok, first} = build(dir, overrides)

    # Without the snapshot's blobs, only the cache can give the same map.
    File.rm_rf!(Path.join(dir, "snapshot/blobs"))
    path = Path.join(dir, "sdmap.json")
    {:ok, second} = SdmapCore.build(path, plugins())
    assert second.map == first.map

    write_config(dir, %{"inferencers" => [%{"type" => "pairs", "options" => %{"value" => 62}}]})
    {:ok, third} = SdmapCore.build(path, plugins())
    refute third.map == first.map
  end

  test "an inferencer gets the estimates of the ones before it" do
    config = config([%{"type" => "summary"}, %{"type" => "pairs"}])
    plugins = Plugins.new([SdmapCore.Test.Pairs, SdmapCore.Test.Summary])
    [a, b, c] = Enum.map(~w(x.A x.B x.C), &Element.new("class", "s", &1))
    result = Infer.run(config, plugins, [a, b, c], [])

    assert [%{type: "pairs", status: :ran}, %{type: "summary", status: :ran}] =
             result.inferencers

    # Three pairs and a family before it.
    assert [%{value: 4}] = for(i <- result.inferences, i.method == "summary", do: i)
  end

  for how <- ~w(crash error unknown_element wrong_id value twice three match_three) do
    test "a broken inferencer (#{how}) is reported and left out" do
      config =
        config([
          %{"type" => "broken", "options" => %{"how" => unquote(how)}},
          %{"type" => "pairs"}
        ])

      plugins = Plugins.new([SdmapCore.Test.Broken, SdmapCore.Test.Pairs])
      elements = Enum.map(~w(x.A x.B x.C), &Element.new("class", "s", &1))
      result = Infer.run(config, plugins, elements, [])

      assert [%{type: "broken", status: :failed}, %{type: "pairs", status: :ran}] =
               result.inferencers

      assert Enum.all?(result.inferences, &(&1.method == "pairs"))
      assert [%{severity: :error, location: %{"inferencer" => "broken"}} | _] = result.diagnostics
    end
  end

  test "a match joins exactly two contracts" do
    config = config([%{"type" => "broken", "options" => %{"how" => "match_three"}}])
    plugins = Plugins.new([SdmapCore.Test.Broken])
    elements = Enum.map(~w(x.A x.B x.C), &Element.new("class", "s", &1))
    assert [%{status: :failed}] = Infer.run(config, plugins, elements, []).inferencers
    assert [%{status: :ran}] = Infer.run(config, plugins, Enum.take(elements, 2), []).inferencers
  end

  property "estimates do not depend on the order of elements and links" do
    elements = Enum.map(~w(x.A x.B x.C x.D), &Element.new("class", "s", &1))
    [a, b | _] = elements
    links = [Link.new("references", a.id, b.id)]
    config = config([%{"type" => "summary"}, %{"type" => "pairs"}])
    plugins = Plugins.new([SdmapCore.Test.Pairs, SdmapCore.Test.Summary])
    expected = Infer.run(config, plugins, elements, links)

    check all(shuffled <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1)) do
      assert Infer.run(config, plugins, shuffled, links) == expected
    end
  end

  defp config(inferencers) do
    doc = %{
      "name" => "Test",
      "snapshot" => "snapshot",
      "sources" => [],
      "outputs" => [],
      "inferencers" => inferencers
    }

    Config.from_doc(doc, "/nowhere/sdmap.json")
  end
end
