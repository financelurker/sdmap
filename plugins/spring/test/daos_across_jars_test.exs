# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.DaosAcrossJarsTest do
  use ExUnit.Case, async: false

  import SdmapSpring.TestHelper, only: [shop_with_tables: 0]

  alias SdmapSdk.Element
  alias SdmapSpring.{Analyzer, Daos}

  Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

  @package "io.sdmap.shop.catalog."
  @generic ~w(GenericDao EntityService)
  @bound ~w(TagDao ProductCatalogService)

  # The shop with classes in JARs of their own, `{id, classes}`.
  defp split(jars) do
    input = shop_with_tables()
    [app] = input.sources
    moved = for {id, names} <- jars, name <- names, into: %{}, do: {@package <> name, id}

    %{attributes: attributes} = Enum.find(input.elements, &(&1.type == "artifact"))
    attributes = Map.take(attributes, ["layout"])

    artifacts =
      for {id, _} <- jars,
          do: Element.new("artifact", id, "artifact", name: id, attributes: attributes)

    ids = Map.new(artifacts, &{&1.source, &1.id})

    elements =
      for e <- input.elements do
        case moved[e.key |> String.split("#") |> hd()] do
          nil -> e
          id when e.type == "unit" -> %{e | source: id, parent: ids[id]}
          id -> %{e | source: id}
        end
      end

    # Each reads its classes from the same file.
    read = fn _id, item -> input.read.(app.id, item) end
    sources = [app | for({id, _} <- jars, do: %{app | id: id})]
    %{input | sources: sources, elements: artifacts ++ elements, read: read}
  end

  defp data_links(input) do
    {:ok, contribution} = Analyzer.analyze(input)

    for %{type: type} = l when type in ["reads", "writes"] <- contribution.links,
        into: MapSet.new(),
        do: {type, l.from, l.to, l.attributes}
  end

  test "the generic class, the one that binds the entity and the caller may be in three JARs" do
    whole = data_links(shop_with_tables())
    assert data_links(split([{"base", @generic}])) == whole
    assert data_links(split([{"base", @generic}, {"core", @bound}])) == whole
    assert data_links(split([{"core", @generic ++ @bound}])) == whole
  end

  test "what a repository declares itself counts for a generic service that calls it" do
    input = shop_with_tables()
    key = @package <> "ProductRepository"
    repository = Enum.find(input.elements, &(&1.type == "unit" and &1.key == key))
    text = "select p from Product p left join fetch p.tags"

    own =
      Element.new("function", repository.source, "#{key}#save(Ljava/lang/Object;)V",
        parent: repository.id,
        attributes: %{
          "annotations" => [
            %{
              "type" => "org.springframework.data.jpa.repository.Query",
              "values" => %{"value" => text}
            }
          ],
          "parameters" => ["java.lang.Object"]
        }
      )

    # `CatalogAdmin.change` calls `EntityService.update`, which calls `repository.save`.
    tags = fn input ->
      {:ok, contribution} = Analyzer.analyze(input)
      names = Map.new(input.elements ++ contribution.elements, &{&1.id, &1.key <> " "})

      for %{type: type} = l <- contribution.links,
          names[l.from] =~ "CatalogAdmin#change(",
          names[l.to] =~ "shop-app tag ",
          do: {type, names[l.to], l.attributes["via"]}
    end

    assert tags.(input) == []

    assert tags.(%{input | elements: input.elements ++ [own]}) == [
             {"reads", "sql io.sdmap:shop-app tag ",
              [%{"entity" => @package <> "Product", "path" => "tags"}]}
           ]
  end

  test "the order of the JARs does not matter" do
    jars = [{"base", @generic}, {"core", @bound}]
    input = split(jars)

    turned = %{
      input
      | sources: Enum.reverse(input.sources),
        elements: Enum.reverse(input.elements)
    }

    assert data_links(turned) == data_links(input)
  end

  test "more JARs do not repeat what is read of the others" do
    calls = fn n ->
      input = split(for(i <- 1..n, do: {"small#{i}", []}) ++ [{"base", @generic}])
      SdmapTest.CallCount.total([Daos], fn -> Analyzer.analyze(input) end)
    end

    assert calls.(8) / calls.(4) < 1.1
  end

  test "JARs with different classes of one name do not repeat it either" do
    calls = fn n ->
      input = split(for(i <- 1..n, do: {"small#{i}", []}) ++ [{"base", @generic}])

      classes =
        for %{type: "artifact", source: "small" <> i} = artifact <- input.elements do
          attributes = %{"kind" => "class", "access" => [], "fields" => [%{"name" => i}]}
          class = Element.new("unit", artifact.source, "x.App", attributes: attributes)
          %{class | parent: artifact.id}
        end

      input = %{input | elements: input.elements ++ classes}
      SdmapTest.CallCount.total([Daos], fn -> Analyzer.analyze(input) end)
    end

    assert calls.(8) / calls.(4) < 1.1
  end

  # The input with a JAR that has a class of a JAR, bound to another entity.
  defp with_other(input, id, from, class, entity) do
    artifact = Element.new("artifact", id, "artifact", name: id)
    key = @package <> class

    copies =
      for e <- input.elements, e.source == from, hd(String.split(e.key, "#")) == key do
        copy = %{e | source: id, id: id <> e.id}

        if e.type == "unit" do
          super = "#{@package}GenericDao<#{@package}#{entity}>"
          attributes = Map.put(e.attributes, "generic_super", super)
          %{copy | parent: artifact.id, attributes: attributes}
        else
          %{copy | parent: id <> e.parent}
        end
      end

    source = %{hd(input.sources) | id: id}
    %{input | sources: input.sources ++ [source], elements: input.elements ++ [artifact | copies]}
  end

  # What `CatalogAdmin#tag` reads through the `TagDao`, and whether that is sure.
  defp tag(input) do
    {:ok, contribution} = Analyzer.analyze(input)
    by_id = Map.new(input.elements ++ contribution.elements, &{&1.id, &1})

    for %{type: "reads"} = l <- contribution.links,
        String.starts_with?(by_id[l.from].key, @package <> "CatalogAdmin#tag("),
        into: %{},
        do: {by_id[l.to].name, l.attributes["runs"]}
  end

  test "of a class that other JARs have differently, each may be the one that runs" do
    input = split([{"base", @generic}, {"one", ["TagDao"]}])
    assert tag(input) == %{"tag" => nil}

    assert tag(with_other(input, "two", "one", "TagDao", "Product")) ==
             %{"tag" => "possible", "product" => "possible"}

    assert tag(with_other(input, "two", "one", "TagDao", "Tag")) == %{"tag" => nil}
  end

  test "a JAR runs its own class where another has a different one with the name" do
    input = split([{"base", @generic}])

    assert tag(with_other(input, "two", hd(input.sources).id, "TagDao", "Product")) == %{
             "tag" => nil
           }
  end
end
