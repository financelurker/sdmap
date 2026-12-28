# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.ForeignEntities do
  @moduledoc """
  The entities that an artifact may use but does not have itself: those of the
  other artifacts of the map, such as a module of entities.

      // shop-model.jar
      @Entity class Order { … }

      // shop-core.jar
      interface OrderRepository extends JpaRepository<Order, Long> { }

  An entity of the artifact itself comes first. If several other artifacts have
  the class, or JPQL names several entities alike (`Order`), the map does not
  know which one it is: the name is there without tables, and the access is
  left out with the warning `ambiguous_entity`. The effort grows with the
  `maps` links.
  """

  alias SdmapSdk.{Diagnostic, Element, Link}

  @typedoc """
  * `entities`: by class name and entity name, the tables, or
    `{:several, {:entity, name}}` alone if it is not clear which entity it is
  * `sources`: the source of each class that is clear, by its name
  * `tables`: the tables of the classes that are clear, join and collection
    tables included
  """
  @type t :: %{
          entities: %{String.t() => [String.t() | several()]},
          sources: %{String.t() => String.t()},
          tables: MapSet.t(String.t())
        }
  @type several :: {:several, {:entity, String.t()}}

  @doc """
  The entities of other artifacts from `maps`, each entity class with its
  `maps` links, without those that lead to one of the `own` tables.
  `entity_name` gives the name of a class in JPQL.
  """
  @spec find(
          [{Element.t(), Link.t()}],
          MapSet.t(String.t()),
          (Element.t() -> String.t())
        ) :: t()
  def find(maps, own, entity_name) do
    by_class = Enum.group_by(maps, fn {class, _} -> class.key end)

    {here, elsewhere} =
      Enum.split_with(by_class, fn {_, found} -> Enum.any?(found, &(elem(&1, 1).to in own)) end)

    taken = for {key, [{class, _} | _]} <- here, name <- [key, entity_name.(class)], do: name

    clear =
      for {key, [{class, _} | _] = found} <- elsewhere,
          Enum.all?(found, fn {c, _} -> c.id == class.id end),
          do: {key, class, Enum.map(found, &elem(&1, 1))}

    named =
      for {key, [{class, _} | _] = found} <- elsewhere,
          name <- Enum.uniq([key, entity_name.(class)]),
          tables = if(several?(found), do: :several, else: tables(found)),
          do: {name, tables}

    %{
      entities:
        named
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
        |> Map.drop(taken)
        |> Map.new(fn
          {name, [tables]} when is_list(tables) -> {name, tables}
          {name, _} -> {name, [{:several, {:entity, name}}]}
        end),
      sources: Map.new(clear, fn {key, class, _} -> {key, class.source} end),
      tables: for({_, _, links} <- clear, l <- links, into: MapSet.new(), do: l.to)
    }
  end

  defp several?([{class, _} | rest]), do: Enum.any?(rest, fn {c, _} -> c.id != class.id end)

  defp tables(found) do
    for({_, l} <- found, l.attributes["collection"] != true, uniq: true, do: l.to) |> Enum.sort()
  end

  @doc "The warning for an entity `name` that `artifact` uses and several others have."
  @spec ambiguous(Element.t(), String.t()) :: Diagnostic.t()
  def ambiguous(artifact, name) do
    Diagnostic.warning(
      :ambiguous_entity,
      "#{name}: several artifacts of the map have this entity; what the code reads and " <>
        "writes by it is left out",
      %{"source" => artifact.source, "item" => "artifact", "element" => artifact.id}
    )
  end
end
