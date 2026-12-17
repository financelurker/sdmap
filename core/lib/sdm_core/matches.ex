# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.Matches do
  @moduledoc """
  The `matches` links of a map, as the specification's "Matching
  contracts" defines them: found after the analyzers have run, so that
  every map decides the same way whichever analyzer found the contracts.

  Two contract elements are joined if they have different contract ids,
  the same technology and namespace (both `null`, or equal), the same
  concept or one `data` and one `trigger`, and if their address patterns
  (`SdmSpec.Pattern.contract_paths/1`) overlap by the rules of their
  technology (`SdmSpec.Pattern.best_overlap/3`). The link leads from the
  smaller element id to the greater, carries `heuristic: true` and
  `basis` (`pattern` or `suffix`).

  The core knows no technology: which ones have patterns, and how they
  overlap, is the specification's reference code. Only contracts of the
  same technology and namespace and of compatible concepts are compared.
  """

  alias SdmSdk.{Element, Link}
  alias SdmSpec.{Contract, Pattern}

  @doc """
  The `matches` links between the contracts among `elements`, sorted by
  `SdmSdk.Link.sort_key/1`. The result does not depend on the order of
  `elements`.
  """
  @spec links([Element.t()]) :: [Link.t()]
  def links(elements) when is_list(elements) do
    elements
    |> Enum.flat_map(&candidate/1)
    |> Enum.group_by(fn c -> {c.technology, c.namespace, c.family} end)
    |> Enum.sort()
    |> Enum.flat_map(fn {{technology, _, _}, group} -> group_links(technology, group) end)
    |> Enum.sort_by(&Link.sort_key/1)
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
          paths: paths
        }
      ]
    else
      _ -> []
    end
  end

  # Concepts that may be joined: the same one, or data and trigger.
  defp family(concept) when concept in ["data", "trigger"], do: "data"
  defp family(concept), do: concept

  defp group_links(technology, group) do
    sorted = Enum.sort_by(group, & &1.id)

    for {a, i} <- Enum.with_index(sorted),
        b <- Enum.drop(sorted, i + 1),
        a.contract_id != b.contract_id,
        basis = Pattern.best_overlap(technology, a.paths, b.paths),
        basis != nil do
      Link.new("matches", a.id, b.id, %{"heuristic" => true, "basis" => Atom.to_string(basis)})
    end
  end
end
