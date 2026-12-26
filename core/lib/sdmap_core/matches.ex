# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Matches do
  @moduledoc """
  The `matches` links of a map, as the specification's "Matching
  contracts" defines them: found after the analyzers have run, so that
  every map decides the same way whichever analyzer found the contracts.

  Two contract elements are joined if they have different contract ids,
  the same technology and namespace (both `null`, or equal), the same
  concept or one `data` and one `trigger`, and if their address patterns
  (`SdmapSpec.Pattern.contract_paths/1`) overlap by the rules of their
  technology (`SdmapSpec.Pattern.best_overlap/3`), unless a constant path
  segment of one does not fit a typed path variable of the other
  (`SdmapSpec.Pattern.variables_fit?/2`). The link leads from the
  smaller element id to the greater, carries `heuristic: true` and
  `basis` (`pattern` or `suffix`).

  Of a technology whose addresses name the service
  (`SdmapSpec.Contract.open_namespace?/1`, such as `grpc`), a contract of
  unknown namespace (`null`) is also joined with each contract of a known
  namespace and the same address and family of concepts, with `basis`
  `namespace`.

  The core knows no technology: which ones have patterns, and how they
  overlap, is the specification's reference code. Only contracts of the
  same technology and namespace and of compatible concepts are compared,
  by `SdmapSpec.PatternPairs`; all pairs of them only where that gives up.
  """

  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.{Contract, Pattern, PatternPairs}

  @doc """
  The kinds of facts (see `SdmapSdk.Analyzer`) the links depend on: the
  contract elements, and the attributes of them that are compared, should
  an analyzer add them to such an element later.
  """
  @spec reads() :: [String.t()]
  def reads do
    types = Contract.concepts() |> Map.keys() |> Enum.sort()
    types ++ for(t <- types, a <- ["contract", "file", "http"], do: t <> "." <> a)
  end

  @doc """
  The `matches` links between the contracts among `elements`, sorted by
  `SdmapSdk.Link.sort_key/1`. The result does not depend on the order of
  `elements`.
  """
  @spec links([Element.t()]) :: [Link.t()]
  def links(elements) when is_list(elements) do
    elements
    |> Enum.flat_map(&candidate/1)
    |> Enum.group_by(fn c -> {c.technology, c.namespace, c.family} end)
    |> Enum.sort()
    |> Enum.flat_map(fn {{technology, _, _}, group} -> group_links(technology, group) end)
    |> Enum.concat(open_links(elements))
    |> Enum.sort_by(&Link.sort_key/1)
  end

  # A contract of unknown namespace and one of a known namespace, of a
  # technology whose addresses name the service (`SdmapSpec.Contract.open_namespace?/1`),
  # with the same address and family of concepts.
  defp open_links(elements) do
    elements
    |> Enum.flat_map(&open_candidate/1)
    |> Enum.group_by(&{&1.technology, &1.family, &1.address})
    |> Enum.sort()
    |> Enum.flat_map(fn {_, group} ->
      {unknown, known} = Enum.split_with(group, &is_nil(&1.namespace))

      for a <- unknown, b <- known, a.contract_id != b.contract_id do
        [from, to] = Enum.sort([a.id, b.id])
        Link.new("matches", from, to, %{"heuristic" => true, "basis" => "namespace"})
      end
    end)
  end

  defp open_candidate(%Element{type: type, id: id, attributes: attributes}) do
    with concept when concept != nil <- Contract.concept(type),
         %{"technology" => technology, "id" => contract_id, "address" => address} = contract
         when is_binary(address) <- Map.get(attributes, "contract"),
         true <- Contract.open_namespace?(technology) do
      [
        %{
          id: id,
          family: family(concept),
          technology: technology,
          namespace: contract["namespace"],
          contract_id: contract_id,
          address: address
        }
      ]
    else
      _ -> []
    end
  end

  # A contract with address patterns, as what is compared.
  defp candidate(%Element{type: type, id: id, attributes: attributes}) do
    with concept when concept != nil <- Contract.concept(type),
         %{"technology" => technology, "id" => contract_id} = contract <-
           Map.get(attributes, "contract"),
         [_ | _] = paths <- Pattern.contract_paths(attributes) do
      [
        %{
          id: id,
          concept: concept,
          family: family(concept),
          technology: technology,
          namespace: contract["namespace"],
          contract_id: contract_id,
          paths: paths,
          attributes: attributes
        }
      ]
    else
      _ -> []
    end
  end

  # Concepts that may be joined: the same one, or data and trigger.
  defp family(concept) when concept in ["data", "trigger"], do: "data"
  defp family(concept), do: concept

  # Elements with the same contract and paths are compared once.
  defp group_links(technology, group) do
    contracts = Enum.group_by(group, &{&1.contract_id, &1.paths})
    rows = contracts |> Map.keys() |> Enum.sort() |> Enum.map(&{&1, elem(&1, 1)})

    # In a process of its own: that of the build holds the whole map, which
    # each garbage collection during the search would go through.
    search = Task.async(fn -> PatternPairs.find(technology, rows) end)

    pairs =
      case Task.await(search, :infinity) do
        {:ok, pairs} -> pairs
        :too_many -> compare_all(technology, rows)
      end

    for {{contract_id, _} = x, {other_id, _} = y, basis} <- pairs,
        contract_id != other_id,
        a <- contracts[x],
        b <- contracts[y],
        Pattern.variables_fit?(a.attributes, b.attributes) do
      [from, to] = Enum.sort([a.id, b.id])
      Link.new("matches", from, to, %{"heuristic" => true, "basis" => Atom.to_string(basis)})
    end
  end

  # Each contract against those after it, on all schedulers: the links
  # are sorted afterwards, so the result does not depend on scheduling.
  # Each task takes every n-th contract, so that the group is copied once
  # for each task, and only what the overlap needs of it.
  defp compare_all(technology, rows) do
    tasks = min(4 * System.schedulers_online(), length(rows))

    0..(tasks - 1)//1
    |> Task.async_stream(&overlaps(technology, Enum.drop(rows, &1), tasks),
      ordered: true,
      timeout: :infinity
    )
    |> Enum.flat_map(fn {:ok, found} -> found end)
  end

  # The first contract and every `step`-th after it, against those after each.
  defp overlaps(_technology, [], _step), do: []

  defp overlaps(technology, [{key, paths} | rest] = rows, step) do
    found =
      for {other, other_paths} <- rest,
          basis = Pattern.best_overlap(technology, paths, other_paths),
          do: {key, other, basis}

    found ++ overlaps(technology, Enum.drop(rows, step), step)
  end
end
