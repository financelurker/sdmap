# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmap.Data do
  @moduledoc """
  Turns the map into the data the web page shows.

  The containment tree of the map becomes the zoom levels. Directly below
  each root element (an artifact), the children are grouped into areas:
  the outer surface (API, configuration, database, templates, jobs, files,
  resources),
  the bundled libraries, and the code. Areas are drawn like elements, but
  are not elements of the map. Components (such as Spring beans) are left
  out, since the classes they represent are shown in the code.

  The public Java API (`java` contracts) is shown only where the map
  exposes it (see `SdmSpec.Contract.exposed/2`), as for a library: in the
  area Java API, grouped by class. Otherwise the methods in the code
  already show it.

  Only attributes meant for display are passed on; anything else an
  analyzer recorded stays out of the page.
  """

  alias SdmWebmap.Layout

  @areas [
    {"api", "API", ["operation"]},
    {"java_api", "Java API", ["operation"]},
    {"config", "Configuration", ["config_property", "config_source"]},
    {"database", "Database", ["dataset", "db_routine"]},
    {"templates", "Templates", ["template"]},
    {"jobs", "Jobs", ["trigger"]},
    {"files", "Files", ["dataset", "trigger"]},
    {"resources", "Resources", ["resource_file"]},
    {"libraries", "Libraries", ["library"]},
    {"code", "Code", ["package", "class", "method"]}
  ]

  @shown_attributes ~w(kind access super interfaces annotations source_file fields parameters
                       returns layout purl group artifact version main_class start_class path size
                       view_name media_type defined_in profiles contract http java sql schedule kafka
                       amqp jms grpc spring flyway jpa required secret env jvm_property
                       argument file)

  @doc "The element attributes that the page shows; it leaves out all others."
  @spec shown_attributes() :: [String.t()]
  def shown_attributes, do: @shown_attributes

  @doc "The page data for the given output input, as a JSON-compatible map."
  @spec build(SdmSdk.Output.Input.t()) :: map()
  def build(input) do
    # Components (such as Spring beans) represent classes the Code area
    # already shows; the map view leaves them and their links out.
    elements = Enum.reject(input.elements, &(&1.type == "component"))

    contracts = Enum.filter(elements, &(&1.type in ~w(operation channel trigger)))
    exposed = contracts |> SdmSpec.Contract.exposed(&technology/1) |> MapSet.new(& &1.id)
    elements = Enum.reject(elements, &(java?(&1) and not MapSet.member?(exposed, &1.id)))
    shown = MapSet.new(elements, & &1.id)

    input = %{
      input
      | links:
          Enum.filter(
            input.links,
            &(MapSet.member?(shown, &1.from) and MapSet.member?(shown, &1.to))
          )
    }

    by_id = Map.new(elements, &{&1.id, &1})
    children = Enum.group_by(elements, & &1.parent)

    # The API area holds the operations the map serves; operations it only
    # requests (such as those of an HTTP client) stay outside the areas.
    served = for l <- input.links, l.type == "exposes", into: MapSet.new(), do: l.to

    roots =
      for root <- Map.get(children, nil, []) |> Enum.sort_by(& &1.id) do
        tree(root, children, served, true)
      end

    rects = Layout.layout(roots)
    nodes = roots |> Enum.flat_map(&flatten(&1, nil, 0)) |> Enum.map(&node(&1, by_id, rects))
    index = nodes |> Enum.with_index() |> Map.new(fn {n, i} -> {n["id"], i} end)
    link_types = input.links |> Enum.map(& &1.type) |> Enum.uniq() |> Enum.sort()
    type_index = link_types |> Enum.with_index() |> Map.new()
    {w, h} = Layout.world()

    links =
      for l <- input.links,
          Map.has_key?(index, l.from) and Map.has_key?(index, l.to),
          do: link(index[l.from], index[l.to], type_index[l.type], l.attributes)

    %{
      "name" => input.name,
      "sources" => Enum.map(input.sources, &source/1),
      "world" => %{"width" => w, "height" => h},
      "layers" => nodes |> Enum.flat_map(& &1["layers"]) |> Enum.uniq() |> Enum.sort(),
      "nodes" => nodes,
      "link_types" => link_types,
      "links" => links
    }
  end

  # A link is [from, to, type], plus a 1 if it was found by a heuristic.
  defp link(from, to, type, %{"heuristic" => true}), do: [from, to, type, 1]
  defp link(from, to, type, _attributes), do: [from, to, type]

  defp source(s),
    do: %{
      "id" => s.id,
      "type" => s.type,
      "mode" => Atom.to_string(s.mode),
      "snapshot" => s.snapshot
    }

  defp tree(element, children, served, root?) do
    kids = Map.get(children, element.id, [])

    kid_trees =
      if root? do
        for {key, name, types} <- @areas,
            members = Enum.filter(kids, &in_area?(&1, key, types, served)),
            members != [] do
          id = "area:" <> element.id <> ":" <> key

          %{
            id: id,
            name: name,
            area: key,
            children: area_children(key, id, members, children, served)
          }
        end ++
          Enum.map(
            Enum.reject(kids, &in_any_area?(&1, served)),
            &tree(&1, children, served, false)
          )
      else
        Enum.map(kids, &tree(&1, children, served, false))
      end

    %{id: element.id, name: element.name, children: kid_trees}
  end

  # The Java API, grouped by class: an area per class, named by its
  # simple name, sorted by class.
  defp area_children("java_api", id, members, children, served) do
    members
    |> Enum.group_by(&get_in(&1.attributes, ["java", "class"]))
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {class, ops} ->
      %{
        id: id <> ":" <> to_string(class),
        name:
          class |> to_string() |> String.split(".") |> List.last() |> String.replace("$", "."),
        area: "java_class",
        children: Enum.map(ops, &tree(&1, children, served, false))
      }
    end)
  end

  defp area_children(_key, _id, members, children, served),
    do: Enum.map(members, &tree(&1, children, served, false))

  defp in_area?(%{type: "operation"} = e, "java_api", _types, _served), do: java?(e)

  defp in_area?(%{type: "operation"} = e, _key, types, served),
    do: "operation" in types and MapSet.member?(served, e.id) and not java?(e)

  # Files and folders (the technology `file`) are in the area Files, not
  # in the Database or the Jobs.
  defp in_area?(e, "files", types, _served), do: e.type in types and file?(e)

  defp in_area?(e, key, types, _served) when key in ["database", "jobs"],
    do: e.type in types and not file?(e)

  defp in_area?(e, _key, types, _served), do: e.type in types

  defp in_any_area?(e, served),
    do: Enum.any?(@areas, fn {key, _, types} -> in_area?(e, key, types, served) end)

  defp technology(e), do: get_in(e.attributes, ["contract", "technology"])

  defp java?(e), do: e.type == "operation" and technology(e) == "java"

  defp file?(e), do: technology(e) == "file"

  # Pre-order, so that parents come before their children.
  defp flatten(tree, parent, depth) do
    [{tree, parent, depth} | Enum.flat_map(tree.children, &flatten(&1, tree.id, depth + 1))]
  end

  defp node({tree, parent, depth}, by_id, rects) do
    base = %{
      "id" => tree.id,
      "parent" => parent,
      "depth" => depth,
      "rect" => Map.fetch!(rects, tree.id)
    }

    case Map.fetch(by_id, tree.id) do
      {:ok, e} ->
        Map.merge(base, %{
          "type" => e.type,
          "name" => e.name,
          "key" => e.key,
          "layers" => e.layers,
          "attributes" => Map.take(e.attributes, @shown_attributes)
        })

      :error ->
        layers =
          tree.children |> Enum.flat_map(&layers_of(&1, by_id)) |> Enum.uniq() |> Enum.sort()

        Map.merge(base, %{
          "type" => "area",
          "name" => tree.name,
          "key" => tree.area,
          "layers" => layers,
          "attributes" => %{}
        })
    end
  end

  defp layers_of(tree, by_id) do
    case Map.fetch(by_id, tree.id) do
      {:ok, e} -> e.layers
      :error -> Enum.flat_map(tree.children, &layers_of(&1, by_id))
    end
  end
end
