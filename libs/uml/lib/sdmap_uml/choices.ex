# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Choices do
  @moduledoc """
  What one call does if it takes one of several texts each time it runs
  (`choices` of a link, see the specification's data model), for diagrams:
  the effects of one text stand in an alternative to those of the others.
  """

  alias SdmapUml.Frames

  @typedoc """
  Items of one call: those that happen each time (`:always`) or only with
  some of its texts (`:some`), and of a choice between so many texts the
  items of each alternative, `[]` for texts without an effect in the map.
  """
  @type part(item) ::
          {:always, [item]} | {:some, [item]} | {:one_of, pos_integer(), [[item]]}

  @doc """
  The `items` at the call `node` as parts, in the order of the first item
  of each. `attributes` gives those of the link that an item stands for.

      iex> way = &%{"choices" => [%{"node" => 4, "choice" => "c0", "texts" => [&1], "of" => 2}]}
      iex> links = [%{}, way.(0), way.(1)]
      iex> SdmapUml.Choices.parts(links, 4, & &1) == [
      ...>   {:always, [%{}]},
      ...>   {:one_of, 2, [[way.(0)], [way.(1)]]}
      ...> ]
      true
  """
  @spec parts([item], non_neg_integer() | nil, (item -> map())) :: [part(item)] when item: term()
  def parts(items, node, attributes) do
    placed =
      for {item, i} <- Enum.with_index(items), choice <- at(attributes.(item), node) do
        case choice do
          %{"choice" => set, "texts" => texts, "of" => of} ->
            {{:one_of, set, of}, {i, item, texts}}

          %{} ->
            {:some, {i, item, []}}

          nil ->
            {:always, {i, item, []}}
        end
      end

    placed
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort_by(fn {_part, [{i, _, _} | _]} = found -> {i, elem(found, 0)} end)
    |> Enum.map(fn
      {{:one_of, _set, of}, found} -> {:one_of, of, alternatives(found, of)}
      {part, found} -> {part, Enum.map(found, &elem(&1, 1))}
    end)
  end

  @doc """
  The Mermaid lines of a choice between `of` texts, from those of each
  alternative, or, with `:some`, of what one of them only may bring about.
  `from` is the participant that makes the call.
  """
  @spec lines([[String.t()]], pos_integer() | :some, String.t()) :: [String.t()]
  def lines(ways, :some, _from),
    do: ["  opt with some of its texts"] ++ Frames.indent(Enum.concat(ways)) ++ ["  end"]

  def lines([first | others], of, from) do
    way = &Frames.indent(if &1 == [], do: ["  Note over #{from}: no effect known"], else: &1)

    ["  alt one of #{of} texts" | way.(first)] ++
      Enum.flat_map(others, &["  else" | way.(&1)]) ++ ["  end"]
  end

  defp at(%{"choices" => choices}, node) do
    case Enum.filter(choices, &(&1["node"] == node)) do
      [] -> [nil]
      choices -> choices
    end
  end

  defp at(_attributes, _node), do: [nil]

  defp alternatives(found, of) do
    by_text = for {i, item, texts} <- found, text <- texts, do: {text, {i, item}}
    by_text = Enum.group_by(by_text, &elem(&1, 0), &elem(&1, 1))

    0..(of - 1)
    |> Enum.map(&Map.get(by_text, &1, []))
    |> Enum.uniq()
    |> Enum.map(&Enum.map(&1, fn {_i, item} -> item end))
  end
end
