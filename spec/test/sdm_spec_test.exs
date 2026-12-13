# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSpecTest do
  use ExUnit.Case, async: true

  @examples Path.expand("../examples", __DIR__)

  defp example(kind), do: @examples |> Path.join("#{kind}.json") |> File.read!() |> JSON.decode!()

  test "the schemas are drafts 2020-12 of spec version 0.1.0" do
    for kind <- SdmSpec.kinds() do
      schema = SdmSpec.schema(kind)
      assert schema["$schema"] == "https://json-schema.org/draft/2020-12/schema"
      assert schema["$id"] =~ "/schemas/0.1/#{kind}.schema.json"
    end

    assert SdmSpec.version() == "0.1.0"
  end

  test "the examples are valid and canonically encoded" do
    for kind <- SdmSpec.kinds() do
      source = File.read!(Path.join(@examples, "#{kind}.json"))
      doc = JSON.decode!(source)

      assert SdmSpec.validate(kind, doc) == :ok,
             "#{kind}: #{inspect(SdmSpec.validate(kind, doc))}"

      assert SdmSpec.CanonicalJson.encode!(doc) <> "\n" == source
    end
  end

  test "the map example's source names the snapshot entry by its value id" do
    [entry] = example(:snapshot)["sources"]
    [source] = example(:map)["sources"]
    assert source["snapshot"] == SdmSpec.Id.value_id(entry)
  end

  describe "map rules" do
    test "report unsorted elements, unknown references and circles" do
      map = example(:map)
      [a, b | rest] = map["elements"]

      broken = %{
        map
        | "elements" => [
            %{b | "parent" => a["id"]},
            %{a | "parent" => b["id"], "layers" => ["z", "a"], "source" => "other"}
            | rest
          ],
          "links" => [
            %{
              "type" => "calls",
              "from" => a["id"],
              "to" => String.duplicate("0", 64),
              "attributes" => %{}
            }
          ]
      }

      assert {:error, errors} = SdmSpec.validate(:map, broken)

      # Every element whose parent chain reaches the circle is reported.
      expected = [
        {"/elements/0/parent", "must not lead in a circle"},
        {"/elements/1", "is not sorted after the item before it"},
        {"/elements/1/layers", "must be sorted"},
        {"/elements/1/parent", "must not lead in a circle"},
        {"/elements/1/source", "must be the id of a source of the map"},
        {"/links/0/to", "must be the id of an element of the map"}
      ]

      assert expected -- errors == []
      assert Enum.all?(errors -- expected, &match?({_, "must not lead in a circle"}, &1))
    end

    test "report duplicate links" do
      map = example(:map)
      [link | _] = map["links"]

      assert {:error, [{"/links/1", "duplicates the item before it"}]} =
               SdmSpec.validate(:map, %{map | "links" => [link, link]})
    end

    test "report unsorted analyzers and unknown statuses" do
      map = example(:map)
      [jar, spring] = map["analyzers"]

      assert {:error, [{"/analyzers/1", "is not sorted after the item before it"}]} =
               SdmSpec.validate(:map, %{map | "analyzers" => [spring, jar]})

      assert {:error, [{"/analyzers/0/status", _}]} =
               SdmSpec.validate(:map, %{map | "analyzers" => [%{jar | "status" => "maybe"}]})

      assert {:error, [{"", "is missing the member analyzers"}]} =
               SdmSpec.validate(:map, Map.delete(map, "analyzers"))
    end
  end

  test "report a represents link to itself, a second representer and circles" do
    map = example(:map)
    component = Enum.find(map["elements"], &(&1["type"] == "component"))
    class = Enum.find(map["elements"], &(&1["type"] == "class"))
    package = Enum.find(map["elements"], &(&1["type"] == "package"))
    link = &%{"type" => "represents", "from" => &1["id"], "to" => &2["id"], "attributes" => %{}}
    sorted = &Enum.sort_by(&1, fn l -> {l["from"], l["type"], l["to"]} end)
    index = &Enum.find_index(&1, fn l -> l["from"] == &2["id"] and l["to"] == &3["id"] end)

    links = sorted.([link.(component, class), link.(package, class), link.(class, class)])
    assert {:error, errors} = SdmSpec.validate(:map, %{map | "links" => links})
    second = Enum.max([index.(links, component, class), index.(links, package, class)])

    assert {"/links/#{index.(links, class, class)}/to",
            "must not be the element that represents it"} in errors

    assert {"/links/#{second}/to", "is already represented by another element"} in errors

    circle = sorted.([link.(component, class), link.(class, package), link.(package, component)])
    assert {:error, errors} = SdmSpec.validate(:map, %{map | "links" => circle})

    for {from, to} <- [{component, class}, {class, package}, {package, component}] do
      assert {"/links/#{index.(circle, from, to)}/from",
              "represents an element that it is represented by, in a circle"} in errors
    end
  end

  test "accept a chain of representers" do
    map = example(:map)
    component = Enum.find(map["elements"], &(&1["type"] == "component"))
    class = Enum.find(map["elements"], &(&1["type"] == "class"))
    package = Enum.find(map["elements"], &(&1["type"] == "package"))
    link = &%{"type" => "represents", "from" => &1["id"], "to" => &2["id"], "attributes" => %{}}

    links =
      Enum.sort_by(
        [link.(component, class), link.(package, component)],
        &{&1["from"], &1["type"], &1["to"]}
      )

    assert SdmSpec.validate(:map, %{map | "links" => links}) == :ok
  end

  test "accept the example's represents link" do
    assert [%{"type" => "represents"}] =
             Enum.filter(example(:map)["links"], &(&1["type"] == "represents"))

    assert SdmSpec.validate(:map, example(:map)) == :ok
  end

  describe "snapshot rules" do
    test "report unsorted items" do
      snapshot = example(:snapshot)
      [source] = snapshot["sources"]
      [item] = source["items"]
      source = %{source | "items" => [%{item | "key" => "b"}, %{item | "key" => "a"}]}

      assert SdmSpec.validate(:snapshot, %{snapshot | "sources" => [source]}) ==
               {:error, [{"/sources/0/items/1", "is not sorted after the item before it"}]}
    end
  end

  describe "configuration" do
    test "an analyzer can be disabled" do
      config = %{example(:config) | "analyzers" => [%{"type" => "spring", "enabled" => false}]}
      assert SdmSpec.validate(:config, config) == :ok

      assert {:error, [{"/analyzers/0/enabled", _}]} =
               SdmSpec.validate(:config, %{
                 config
                 | "analyzers" => [%{"type" => "x", "enabled" => "no"}]
               })
    end

    test "reports schema errors with pointers" do
      config = example(:config)
      [source] = config["sources"]

      broken = %{
        config
        | "sources" => [
            Map.delete(%{source | "mode" => "sometimes"}, "revision"),
            Map.delete(source, "revision")
          ],
          "snapshot" => "../outside"
      }

      broken = Map.put(broken, "views", [%{"name" => "Code", "layers" => []}])
      assert {:error, errors} = SdmSpec.validate(:config, Map.put(broken, "extra", 1))

      assert errors == [
               {"/extra", "is not an allowed member"},
               {"/snapshot", "must match the pattern ^(?!/)(?!.*(^|/)\\.\\.(/|$))[^\\\\]+$"},
               {"/sources/0/mode", ~s(must be one of "frozen", "pinned", "refreshed")},
               {"/sources/1", "is missing the member revision"},
               {"/views/0/layers", "must have at least 1 items"},
               {"/views/0/name", "must match the pattern ^[a-z][a-z0-9_-]{0,63}$"}
             ]
    end

    test "reports rule errors" do
      config = example(:config)
      [source] = config["sources"]
      [output] = config["outputs"]

      broken = %{
        config
        | "sources" => [source, %{source | "visibility" => "secret"}],
          "outputs" => [
            output,
            %{output | "max_visibility" => "top"},
            %{output | "path" => "sdm/snapshot/x"}
          ],
          "analyzers" => [%{"type" => "jar"}, %{"type" => "jar"}],
          "views" => [%{"name" => "code"}, %{"name" => "code", "layers" => ["java"]}]
      }

      assert SdmSpec.validate(:config, broken) ==
               {:error,
                [
                  {"/analyzers/1/type", "must be unique"},
                  {"/outputs/1/max_visibility", "must be one of the visibility levels"},
                  {"/outputs/1/path", "must be unique"},
                  {"/outputs/2/path", "must not overlap the snapshot path"},
                  {"/sources/1/id", "must be unique"},
                  {"/sources/1/visibility", "must be one of the visibility levels"},
                  {"/views/1/name", "must be unique"}
                ]}
    end
  end
end
