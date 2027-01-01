# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdkTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.{Element, Enrichment, Link}

  doctest SdmapSdk
  doctest SdmapSdk.Inference
  doctest SdmapSdk.Analyzer, only: [file_reader: 2]

  test "compatibility follows SemVer, with equal minor versions below 1.0.0" do
    assert SdmapSdk.compatible?(SdmapSdk.version())
    refute SdmapSdk.compatible?("1.0.0")
    refute SdmapSdk.compatible?("0.0.9")
    refute SdmapSdk.compatible?("not a version")
    assert SdmapSdk.compatible?("1.2.0", "1.3.1")
    refute SdmapSdk.compatible?("1.4.0", "1.3.1")
    refute SdmapSdk.compatible?("2.0.0", "1.3.1")
  end

  test "elements get the id of type, source and key, and sorted layers" do
    e =
      Element.new("unit", "app", "com.example.Foo",
        name: "Foo",
        layers: ["spring", "java", "java"]
      )

    assert e.id == SdmapSpec.Id.element_id("unit", "app", "com.example.Foo")
    assert e.layers == ["java", "spring"]
    assert Element.new("namespace", "app", "com.example").name == "com.example"
  end

  test "enrichments name an element and get sorted layers" do
    id = SdmapSpec.Id.element_id("unit", "app", "com.example.Foo")
    e = Enrichment.new(id, layers: ["spring", "java", "spring"], attributes: %{"role" => "x"})
    assert e.element == id
    assert e.layers == ["java", "spring"]
    assert e.attributes == %{"role" => "x"}
    assert Enrichment.new(id) == %Enrichment{element: id, layers: [], attributes: %{}}
  end

  test "elements and links in a map satisfy the specification" do
    artifact = Element.new("artifact", "app", "app.jar", layers: ["java"])
    class = Element.new("unit", "app", "com.example.Foo", parent: artifact.id, layers: ["java"])
    other = Element.new("unit", "app", "com.example.Bar", parent: artifact.id, layers: ["java"])
    link = Link.new("references", class.id, other.id)

    map = %{
      "spec_version" => "0.1.0",
      "name" => "App",
      "sources" => [
        %{
          "id" => "app",
          "type" => "jar",
          "mode" => "pinned",
          "snapshot" => SdmapSpec.Id.digest("")
        }
      ],
      "analyzers" => [%{"type" => "jar", "version" => "0.1.0", "status" => "ran"}],
      "elements" =>
        [artifact, class, other]
        |> Enum.sort_by(& &1.id)
        |> Enum.map(&Element.to_json/1),
      "links" => [Link.to_json(link)]
    }

    assert SdmapSpec.validate(:map, map) == :ok
    assert Link.sort_key(link) == {class.id, "references", other.id}
  end

  test "map_nested reports the items and gives each call the item's nested progress" do
    test = self()

    input = %SdmapSdk.Analyzer.Input{
      sources: [],
      read: fn _, _ -> {:error, nil} end,
      elements: [],
      links: [],
      options: %{},
      progress: fn done, total, unit -> send(test, {:outer, done, total, unit}) end,
      nested: fn name ->
        fn done, total, unit -> send(test, {:inner, name, done, total, unit}) end
      end
    }

    result =
      SdmapSdk.Analyzer.map_nested(input, ["a", "b"], "sources", &String.upcase/1, fn item,
                                                                                      input ->
        input.progress.(1, 1, "classes")
        item <> "!"
      end)

    assert result == ["a!", "b!"]

    # The items are worked on at the same time: the outer progress comes in
    # order, each item's own before it is reported done.
    events = collect()

    assert for({:outer, _, _, _} = e <- events, do: e) == [
             {:outer, 0, 2, "sources"},
             {:outer, 1, 2, "sources"},
             {:outer, 2, 2, "sources"}
           ]

    for {name, done} <- [{"A", 1}, {"B", 2}] do
      assert Enum.find_index(events, &(&1 == {:inner, name, 1, 1, "classes"})) <
               Enum.find_index(events, &(&1 == {:outer, done, 2, "sources"}))
    end

    assert length(events) == 5

    assert SdmapSdk.Analyzer.map_nested(input, [], "sources", & &1, fn _, _ -> :x end) == []
    assert collect() == []

    assert_raise ArgumentError, "b", fn ->
      SdmapSdk.Analyzer.map_nested(input, ["a", "b"], "sources", & &1, fn
        "b", _ -> raise ArgumentError, "b"
        item, _ -> item
      end)
    end
  end

  test "map_nested gives each call what is prepared of the input" do
    input = %SdmapSdk.Analyzer.Input{
      sources: ["x", "y"],
      read: fn _, _ -> {:error, nil} end,
      elements: [],
      links: [],
      options: %{}
    }

    count = &length(&1.sources)

    for items <- [["a"], ["a", "b", "c"]] do
      assert SdmapSdk.Analyzer.map_nested(
               input,
               items,
               "sources",
               & &1,
               count,
               &{&1, &2.links, &3}
             ) ==
               for(item <- items, do: {item, [], 2})
    end
  end

  defp collect do
    receive do
      message -> [message | collect()]
    after
      0 -> []
    end
  end

  test "a link that stands for several keeps the choices at their nodes" do
    chosen = &Link.put_places(%{}, [{3, &1, {"c0", &2, 3}}])
    [first, second] = [chosen.(1, [0]), chosen.(1, [2])]
    always = Link.put_places(%{}, [{3, 1}])
    possible = Link.put_places(%{}, [{5, 2, :possible}])

    assert %{"choices" => [%{"texts" => [0, 2]}], "runs" => "possible"} =
             Link.join_places(%{}, [first, second])

    # What happens each time does not depend on the text.
    assert Link.join_places(%{}, [first, always]) == always

    joined = Link.join_places(%{}, [possible, first])
    assert joined == Link.join_places(%{}, [first, possible])
    assert [%{"node" => 1, "choice" => "c0"}, %{"node" => 2} = last] = joined["choices"]
    assert last == %{"node" => 2}

    # The calls that make the texts count only if all are known.
    made = Link.put_places(%{}, [{3, 1, {"c0", [{1, 8}], 3}}])
    assert [%{"made_at" => [8]}] = made["choices"]
    assert [%{"texts" => [0, 1]} = both] = Link.join_places(%{}, [made, first])["choices"]
    refute is_map_key(both, "made_at")

    # So do the constants of a caller that tell the texts.
    given = fn field, text ->
      %{"tests" => %{"field" => field}, "in" => [%{"constant" => text}]}
    end

    # One text that two nodes make, at the same call, counts once.
    again = Link.put_places(%{}, [{3, 1, {"c0", [{1, 9}], 3}}])
    assert [%{"texts" => [1]} = once] = Link.join_places(%{}, [made, again])["choices"]
    refute is_map_key(once, "made_at")
    made_first = Link.put_places(%{}, [{3, 1, {"c0", [{0, 8}], 3}}])
    plain = Link.put_places(%{}, [{3, 1, {"c0", [1], 3}}])
    assert [%{"texts" => [0, 1]}] = Link.join_places(%{}, [made_first, plain])["choices"]

    told = &Link.put_places(%{}, [{3, 1, {"c0", [{&1, given.(&2, &3)}], 3}}])
    [a, b] = [told.(0, "table", "a"), told.(1, "table", "b")]
    assert [%{"given" => %{"in" => [%{"constant" => "a"}]}}] = a["choices"]
    assert [%{"texts" => [0, 1]} = both] = Link.join_places(%{}, [a, b])["choices"]

    assert both["given"] == %{
             given.("table", "a")
             | "in" => for(c <- ~w(a b), do: %{"constant" => c})
           }

    for other <- [first, made, told.(2, "other", "c")] do
      [both] = Link.join_places(%{}, [a, other])["choices"]
      refute is_map_key(both, "given") or is_map_key(both, "made_at")
    end

    other = Link.put_places(%{}, [{7, 4}])
    assert %{"nodes" => [1, 4], "choices" => [_]} = both = Link.join_places(%{}, [first, other])
    refute is_map_key(both, "runs")
  end
end
