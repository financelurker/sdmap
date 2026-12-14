# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.Query do
  @moduledoc """
  Small, precise questions to a built map, for people and coding agents
  that should not read the whole map.

  Every function works on elements and links that are already filtered to
  a visibility level (`SdmCore.Build.filter/4`) and knows no plugin. Results
  are sorted by stable keys, so the same map and arguments always give the
  same result, whatever order the elements and links come in. Lists are cut
  to a limit; the result says how many there were in total.

  An element is named by a **reference**: its id, a unique prefix of its id
  of at least 8 digits, `TYPE:KEY` (such as `class:com.example.Foo`), its
  key, or its name, tried in that order. A reference that matches several
  elements is ambiguous (a Spring bean and its class share their key, for
  example); the candidates are returned.
  """

  alias SdmSdk.{Element, Link}

  # Realization links lead from the code to the contract it realizes.
  @entry_links SdmSpec.Contract.realization_links()

  # Contracts through which behaviour is reached or reaches out: operations,
  # channels and triggers. Datasets are state, not entries.
  @entry_types ~w(operation channel trigger)
  @max_candidates 20

  @typedoc "A list cut to a limit, with the number of items before the cut."
  @type page(item) :: %{items: [item], total: non_neg_integer()}

  @typedoc "Why a reference names no single element."
  @type ref_error :: {:not_found, String.t()} | {:ambiguous, String.t(), [Element.t()]}

  @typedoc "One step of `links/4`: how deep, which way, which link, from which element, to which one."
  @type hop :: %{
          depth: pos_integer(),
          direction: :in | :out,
          link: Link.t(),
          via: Element.t(),
          element: Element.t()
        }

  @typedoc "An element with its parents and its number of links by direction and type."
  @type detail :: %{
          element: Element.t(),
          ancestors: [Element.t()],
          links_out: %{String.t() => pos_integer()},
          links_in: %{String.t() => pos_integer()}
        }

  @doc "The element types that `entries/3` lists."
  @spec entry_types() :: [String.t()]
  def entry_types, do: @entry_types

  @doc """
  Elements whose key or name contains `term`, ignoring case. Exact matches
  come first, then those that start with the term, then the rest; within
  each, by key and id. Option `types` keeps only elements of these types.
  """
  @spec find([Element.t()], String.t(), [String.t()], pos_integer()) :: page(Element.t())
  def find(elements, term, types, limit) do
    needle = String.downcase(term)

    elements
    |> of_types(types)
    |> Enum.flat_map(fn e ->
      case rank(e, needle) do
        nil -> []
        rank -> [{{rank, e.key, e.id}, e}]
      end
    end)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
    |> page(limit)
  end

  defp rank(e, needle) do
    texts = [String.downcase(e.key), String.downcase(e.name)]

    cond do
      needle in texts -> 0
      Enum.any?(texts, &String.starts_with?(&1, needle)) -> 1
      Enum.any?(texts, &String.contains?(&1, needle)) -> 2
      true -> nil
    end
  end

  @doc "Resolves a reference to one element."
  @spec resolve([Element.t()], String.t()) :: {:ok, Element.t()} | {:error, ref_error()}
  def resolve(elements, ref) do
    matchers = [
      &(&1.id == ref),
      &(byte_size(ref) >= 8 and String.starts_with?(&1.id, ref)),
      &(&1.type <> ":" <> &1.key == ref),
      &(&1.key == ref),
      &(&1.name == ref)
    ]

    Enum.find_value(matchers, {:error, {:not_found, ref}}, fn match? ->
      case elements |> Enum.filter(match?) |> sort() do
        [] -> nil
        [one] -> {:ok, one}
        many -> {:error, {:ambiguous, ref, Enum.take(many, @max_candidates)}}
      end
    end)
  end

  @doc """
  One element with its chain of parents (the outermost first) and the
  number of its outgoing and incoming links by type.
  """
  @spec show([Element.t()], [Link.t()], String.t()) :: {:ok, detail()} | {:error, ref_error()}
  def show(elements, links, ref) do
    with {:ok, element} <- resolve(elements, ref) do
      by_id = Map.new(elements, &{&1.id, &1})

      {:ok,
       %{
         element: element,
         ancestors: ancestors(element, by_id, []),
         links_out:
           links |> Enum.filter(&(&1.from == element.id)) |> Enum.frequencies_by(& &1.type),
         links_in: links |> Enum.filter(&(&1.to == element.id)) |> Enum.frequencies_by(& &1.type)
       }}
    end
  end

  defp ancestors(%{parent: nil}, _by_id, acc), do: acc

  defp ancestors(%{parent: parent}, by_id, acc) do
    case by_id[parent] do
      nil -> acc
      p -> ancestors(p, by_id, [p | acc])
    end
  end

  @doc """
  The elements reached from one element over its links, breadth first, up
  to `depth` steps: `direction` `:out` follows links from it, `:in` to it,
  `:both` either way. `types` keeps only links of these types (all if
  empty). Each element is reached once, at its smallest depth; per depth,
  hops are sorted by direction, link type, key and id.
  """
  @spec links([Element.t()], [Link.t()], String.t(), keyword()) ::
          {:ok, Element.t(), page(hop())} | {:error, ref_error()}
  def links(elements, links, ref, opts) do
    with {:ok, start} <- resolve(elements, ref) do
      by_id = Map.new(elements, &{&1.id, &1})
      links = Enum.filter(links, &(opts[:types] in [nil, []] or &1.type in opts[:types]))
      directions = directions(Keyword.get(opts, :direction, :out))
      out = Enum.group_by(links, & &1.from)
      inc = Enum.group_by(links, & &1.to)
      index = %{out: out, in: inc}

      hops =
        walk(
          [start],
          1,
          Keyword.get(opts, :depth, 1),
          directions,
          index,
          by_id,
          %{start.id => true},
          []
        )

      {:ok, start, page(hops, Keyword.get(opts, :limit, 50))}
    end
  end

  defp directions(:both), do: [:in, :out]
  defp directions(direction), do: [direction]

  defp walk([], _depth, _max, _dirs, _index, _by_id, _seen, acc), do: acc
  defp walk(_frontier, depth, max, _dirs, _index, _by_id, _seen, acc) when depth > max, do: acc

  defp walk(frontier, depth, max, dirs, index, by_id, seen, acc) do
    candidates =
      for via <- frontier,
          dir <- dirs,
          link <- Map.get(index[dir], via.id, []),
          other = by_id[if(dir == :out, do: link.to, else: link.from)],
          other != nil,
          do: %{depth: depth, direction: dir, link: link, via: via, element: other}

    {hops, seen} =
      candidates
      |> Enum.sort_by(&{&1.direction, &1.link.type, &1.element.key, &1.element.id, &1.via.id})
      |> Enum.reduce({[], seen}, fn hop, {hops, seen} ->
        if Map.has_key?(seen, hop.element.id),
          do: {hops, seen},
          else: {[hop | hops], Map.put(seen, hop.element.id, true)}
      end)

    hops = Enum.reverse(hops)
    walk(Enum.map(hops, & &1.element), depth + 1, max, dirs, index, by_id, seen, acc ++ hops)
  end

  @doc """
  The contracts of the system that behaviour runs through: the operations
  it serves or requests (such as HTTP endpoints), the channels it listens
  on or sends to, and the triggers that start it (such as schedules), each
  with the methods that realize it (sorted by key and id).
  Entries are sorted by type, key and id. `types` keeps only these types.
  """
  @spec entries([Element.t()], [Link.t()], [String.t()], pos_integer()) ::
          page(%{element: Element.t(), methods: [Element.t()]})
  def entries(elements, links, types, limit) do
    by_id = Map.new(elements, &{&1.id, &1})

    methods =
      for l <- links,
          Map.has_key?(@entry_links, l.type),
          {contract, method} = {l.to, l.from},
          by_id[method] != nil,
          reduce: %{} do
        acc -> Map.update(acc, contract, [by_id[method]], &[by_id[method] | &1])
      end

    elements
    |> Enum.filter(&(&1.type in @entry_types))
    |> of_types(types)
    |> Enum.sort_by(&{&1.type, &1.key, &1.id})
    |> Enum.map(&%{element: &1, methods: methods |> Map.get(&1.id, []) |> sort() |> Enum.uniq()})
    |> page(limit)
  end

  defp of_types(elements, []), do: elements
  defp of_types(elements, types), do: Enum.filter(elements, &(&1.type in types))

  defp sort(elements), do: Enum.sort_by(elements, &{&1.key, &1.id})

  defp page(items, limit), do: %{items: Enum.take(items, limit), total: length(items)}
end
