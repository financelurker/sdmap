# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapThymeleafSpring.Facts do
  @moduledoc """
  What earlier analyzers found that a template's page depends on, read
  from the map (`SdmapSdk.Dialect.Context`):

    * the handler methods that show a view: those whose `spring.views`
      return its name as a `view`, and those that `renders` its template;
    * the paths of the `http` operations they `exposes`: the URLs the page
      is shown at;
    * the attributes of their models (`spring.model`) with the classes of
      their types;
    * the fields of classes (`fields`, declared and inherited), to check
      a field path and to follow it to the class of its items.

  Every list is sorted, so that nothing depends on the order of the map.
  """

  alias SdmapSdk.Dialect.Context
  alias SdmapSdk.Element

  @collections ~w(java.util.List java.util.Set java.util.Collection java.lang.Iterable
                  java.util.SortedSet java.util.NavigableSet java.util.ArrayList
                  java.util.LinkedList java.util.HashSet java.util.LinkedHashSet
                  java.util.TreeSet java.util.Optional)
  @max_depth 16

  @enforce_keys [:by_id, :classes, :views, :renders, :exposes, :templates]
  defstruct [:by_id, :classes, :views, :renders, :exposes, :templates]

  @type t :: %__MODULE__{
          by_id: %{SdmapSpec.Id.t() => Element.t()},
          classes: %{String.t() => SdmapSpec.Id.t()},
          views: %{String.t() => [SdmapSpec.Id.t()]},
          renders: %{SdmapSpec.Id.t() => [SdmapSpec.Id.t()]},
          exposes: %{SdmapSpec.Id.t() => [SdmapSpec.Id.t()]},
          templates: %{{String.t(), String.t()} => SdmapSpec.Id.t()}
        }

  @typedoc "A model attribute: the class of its type (`nil` if not in the map) and whether the binding is inferred."
  @type attribute :: %{class: Element.t() | nil, heuristic: boolean()}

  @doc "The facts of a context."
  @spec new(Context.t()) :: t()
  def new(%Context{} = context) do
    by_id = context.by_id

    views =
      for e <- context.elements,
          e.type == "function",
          v <- get_in(e.attributes, ["spring", "views"]) || [],
          v["kind"] == "view",
          is_binary(v["target"]),
          reduce: %{} do
        acc -> Map.update(acc, v["target"], [e.id], &[e.id | &1])
      end

    %__MODULE__{
      by_id: by_id,
      classes: for(e <- context.elements, e.type == "unit", into: %{}, do: {e.key, e.id}),
      views: Map.new(views, fn {k, ids} -> {k, ids |> Enum.uniq() |> Enum.sort()} end),
      renders: group(context.links, "renders", by_id, & &1.to, & &1.from),
      exposes: group(context.links, "exposes", by_id, & &1.from, & &1.to),
      templates:
        for(e <- context.elements, e.type == "template", into: %{}, do: {{e.source, e.key}, e.id})
    }
  end

  defp group(links, type, by_id, by, value) do
    links
    |> Enum.filter(
      &(&1.type == type and Map.has_key?(by_id, &1.from) and is_map_key(by_id, &1.to))
    )
    |> Enum.group_by(by, value)
    |> Map.new(fn {k, v} -> {k, v |> Enum.uniq() |> Enum.sort()} end)
  end

  @doc """
  The handler methods that show the page of a template: those whose
  views return `view` (if not `nil`), and those that `renders` the
  template of `source` and `key`. Sorted by id.
  """
  @spec handlers(t(), String.t(), String.t() | nil, String.t() | nil) :: [SdmapSpec.Id.t()]
  def handlers(%__MODULE__{} = facts, source, key, view) do
    by_view = if view, do: Map.get(facts.views, view, []), else: []

    rendering =
      case facts.templates[{source, key}] do
        nil -> []
        template -> Map.get(facts.renders, template, [])
      end

    (by_view ++ rendering) |> Enum.uniq() |> Enum.sort()
  end

  @doc """
  The URL paths that `methods` serve, by the `http` operations they
  `exposes`: `{namespace, path}` with the path of the contract's address
  (such as `/owners/{}/edit`), sorted.
  """
  @spec paths(t(), [SdmapSpec.Id.t()]) :: [{String.t() | nil, String.t()}]
  def paths(%__MODULE__{} = facts, methods) do
    for m <- methods,
        op_id <- Map.get(facts.exposes, m, []),
        %Element{attributes: %{"contract" => %{"technology" => "http"} = c}} <- [
          facts.by_id[op_id]
        ],
        [_method, path] <- [String.split(c["address"] || "", " ", parts: 2)],
        String.starts_with?(path, "/"),
        uniq: true do
      {c["namespace"], path}
    end
    |> Enum.sort_by(fn {ns, path} -> {ns || "", path} end)
  end

  @doc """
  The model attributes that `methods` hand to their view, by name: from
  `spring.model`, without flash attributes (those go to a redirect's
  target). Where the methods give a name different types, the smallest
  class key wins and the attribute is heuristic.
  """
  @spec model(t(), [SdmapSpec.Id.t()]) :: %{String.t() => attribute()}
  def model(%__MODULE__{} = facts, methods) do
    entries =
      for m <- methods,
          %Element{} = method <- [facts.by_id[m]],
          a <- get_in(method.attributes, ["spring", "model"]) || [],
          a["flash"] != true,
          is_binary(a["name"]),
          do: a

    entries
    |> Enum.group_by(& &1["name"])
    |> Map.new(fn {name, list} ->
      types = list |> Enum.map(& &1["type"]) |> Enum.uniq() |> Enum.sort_by(&(&1 || ""))

      class = Enum.find_value(types, &class(facts, &1))

      {name,
       %{
         class: class,
         heuristic: length(types) > 1 or Enum.all?(list, &(&1["heuristic"] == true))
       }}
    end)
  end

  @doc """
  The item class of a model attribute that is a collection, such as
  `Owner` for a `List<Owner>`, or `nil`.
  """
  @spec items(t(), [SdmapSpec.Id.t()], String.t()) :: Element.t() | nil
  def items(%__MODULE__{} = facts, methods, name) do
    Enum.find_value(
      for(
        m <- methods,
        %Element{} = method <- [facts.by_id[m]],
        a <- get_in(method.attributes, ["spring", "model"]) || [],
        a["name"] == name and a["flash"] != true,
        do: a
      )
      |> Enum.sort_by(&{&1["type"] || "", &1["generic_type"] || ""}),
      fn a ->
        item = item_type(a["type"], a["generic_type"])
        item && class(facts, item)
      end
    )
  end

  @doc """
  Follows a field path from `class`: `{:ok, class}` with the class the
  path ends in (`nil` for a type that is not a class of the map, such as
  `String`), or `:error` if a part is not a field. A step through a
  collection or an array goes on with its item type.
  """
  @spec follow(t(), Element.t(), [String.t()]) :: {:ok, Element.t() | nil} | :error
  def follow(_facts, class, []), do: {:ok, class}
  def follow(_facts, nil, [_ | _]), do: :error

  def follow(facts, %Element{} = class, [part | rest]) do
    case field(facts, class, part, 0) do
      nil ->
        :error

      f ->
        type = item_type(f["type"], f["generic_type"]) || f["type"]
        follow(facts, class(facts, type), rest)
    end
  end

  @doc """
  The class a field path ends in, as `follow/3`, if it is a collection:
  the class of its items. `nil` if it is not one of a class of the map.
  """
  @spec item_class(t(), Element.t(), [String.t()]) :: Element.t() | nil
  def item_class(facts, %Element{} = class, parts) when parts != [] do
    {init, [last]} = Enum.split(parts, -1)

    with {:ok, %Element{} = owner} <- follow(facts, class, init),
         %{} = f <- field(facts, owner, last, 0),
         item when is_binary(item) <- item_type(f["type"], f["generic_type"]) do
      class(facts, item)
    else
      _ -> nil
    end
  end

  def item_class(_facts, _class, _parts), do: nil

  # A field declared in the class or one of its super classes in the map.
  defp field(_facts, _class, _name, depth) when depth > @max_depth, do: nil

  defp field(facts, class, name, depth) do
    Enum.find(class.attributes["fields"] || [], &(&1["name"] == name)) ||
      case class(facts, class.attributes["super"]) do
        nil -> nil
        super -> field(facts, super, name, depth + 1)
      end
  end

  defp class(facts, key), do: facts.by_id[facts.classes[key]]

  # The item type of a collection or an array type, or `nil`.
  defp item_type(type, generic) when is_binary(type) do
    cond do
      String.ends_with?(type, "[]") ->
        String.trim_trailing(type, "[]")

      type in @collections and is_binary(generic) ->
        case Regex.run(~r/\A[\w.$]+<([\w.$]+)>\z/, generic) do
          [_, item] -> item
          nil -> nil
        end

      true ->
        nil
    end
  end

  defp item_type(_type, _generic), do: nil
end
