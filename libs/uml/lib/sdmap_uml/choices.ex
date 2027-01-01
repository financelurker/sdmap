# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Choices do
  @moduledoc """
  What one call does if it takes one of several texts each time it runs
  (`choices` of a link, see the specification's data model), for diagrams:
  the effects of one text stand in an alternative to those of the others, in the
  blocks of the calls that make the texts (`made_at`) if they tell which text it is.
  """

  alias SdmapReach.Blocks
  alias SdmapUml.Frames

  @typedoc """
  Items of one call: those that happen each time (`:always`) or only with
  some of its texts (`:some`), and of a choice between so many texts the
  items of each alternative, `[]` for texts without an effect in the map.
  """
  @type part(item) ::
          {:always, [item]} | {:some, [item]} | {:one_of, of(), [[item]]}
  @type of :: pos_integer() | {SdmapSdk.Element.t(), [Blocks.block()]}

  @typedoc "A method, and for its nodes the ways of its blocks that lead there (`made/2`)."
  @opaque made :: {SdmapSdk.Element.t(), %{non_neg_integer() => [[term()]]}}

  @typedoc "The choices of a link by the node of their call (`by_node/1`)."
  @type by_node :: %{non_neg_integer() => [map()]}

  @doc "The `choices` of the attributes of a link by their nodes, so that none is looked for at each."
  @spec by_node(map()) :: by_node()
  def by_node(attributes), do: Enum.group_by(attributes["choices"] || [], & &1["node"])

  @doc "Where the calls of a `method` stand that make the texts of `choices`."
  @spec made(SdmapSdk.Element.t(), [map()]) :: made()
  def made(method, choices) do
    nodes =
      for %{"node" => node, "made_at" => made_at} <- choices,
          n <- [node | made_at],
          uniq: true,
          do: n

    blocks = if nodes != [], do: Blocks.read(method.attributes["control_flow"], nodes)
    {method, (blocks || []) |> ways([]) |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))}
  end

  defp ways(blocks, outer) do
    for {block, at} <- Enum.with_index(blocks),
        {i, step, on} <- steps(block),
        found <- if(step, do: ways(on, [{at, i, step} | outer]), else: [{i, Enum.reverse(outer)}]),
        do: found
  end

  defp steps({:node, i}), do: [{i, nil, []}]
  defp steps({:choice, ways}), do: for({{c, on}, i} <- Enum.with_index(ways), do: {i, c, on})
  defp steps({:loop, _, _, on}), do: [{0, :loop, on}]
  defp steps({:try, on, _options}), do: [{0, :try, on}]
  defp steps(_end), do: []

  @doc """
  The `items` at the call `node` as parts, in the order of the first item
  of each. `choices` gives those of the link that an item stands for, by their nodes.

      iex> way = &%{4 => [%{"node" => 4, "choice" => "c0", "texts" => [&1], "of" => 2}]}
      iex> links = [%{}, way.(0), way.(1)]
      iex> SdmapUml.Choices.parts(links, 4, & &1) == [
      ...>   {:always, [%{}]},
      ...>   {:one_of, 2, [[way.(0)], [way.(1)]]}
      ...> ]
      true
  """
  @spec parts([item], non_neg_integer() | nil, (item -> by_node()), made() | nil) :: [part(item)]
        when item: term()
  def parts(items, node, choices, made \\ nil) do
    placed =
      for {item, i} <- Enum.with_index(items), choice <- Map.get(choices.(item), node, [nil]) do
        case choice do
          %{"choice" => set, "texts" => texts, "of" => of} ->
            {{:one_of, set, of}, {i, item, texts, choice["made_at"]}}

          %{} ->
            {:some, {i, item}}

          nil ->
            {:always, {i, item}}
        end
      end

    placed
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort_by(fn {part, [first | _]} -> {elem(first, 0), part} end)
    |> Enum.map(fn
      {{:one_of, _set, of}, found} ->
        in_blocks(found, of, node, made) || {:one_of, of, alternatives(found, of)}

      {part, found} ->
        {part, Enum.map(found, &elem(&1, 1))}
    end)
  end

  # The blocks of the calls that make the texts, if each text has one of its own
  # and only one of them runs.
  defp in_blocks(_found, _of, _node, nil), do: nil

  defp in_blocks(found, of, node, {method, ways}) do
    calls = for {_, item, _, made_at} <- found, call <- made_at || [], do: {call, item}
    items = Enum.group_by(calls, &elem(&1, 0), &elem(&1, 1))
    texts = for {_, _, texts, _} <- found, text <- texts, uniq: true, do: text
    paths = for {call, _} <- items, [way] <- [ways[call]], do: {call, way}

    with [here] <- ways[node],
         true <- length(paths) == of and length(texts) == of,
         [_ | _] = blocks <- nest(paths, here),
         do: {:one_of, {method, blocks}, for(call <- Blocks.nodes(blocks), do: items[call])},
         else: (_ -> nil)
  catch
    :several -> nil
  end

  # The blocks that the ways to some nodes go through, from where they part. What
  # is made in a loop round it alone may come from any of its runs.
  defp nest([{node, []}], _here), do: [{:node, node}]

  defp nest(paths, here) do
    at = for {_node, way} <- paths, uniq: true, do: way != [] and elem(hd(way), 0)
    if not match?([at] when is_integer(at), at), do: throw(:several)
    step = &List.first(elem(&1, 1))
    steps = paths |> Enum.group_by(step, fn {node, [_ | way]} -> {node, way} end) |> Enum.sort()

    case {steps, here} do
      {[{step, inner}], [step | here]} -> nest(inner, here)
      {[{{_, _, :loop}, _}], _here} -> throw(:several)
      {[{_step, inner}], _here} -> nest(inner, [])
      _ -> [{:choice, for({{_, _, condition}, inner} <- steps, do: {condition, nest(inner, [])})}]
    end
  end

  @doc """
  The Mermaid lines of a choice between `of` texts, from those of each
  alternative, or, with `:some`, of what one of them only may bring about.
  `from` is the participant that makes the call.
  """
  @spec lines([[String.t()]], of() | :some, String.t()) :: [String.t()]
  def lines(ways, :some, _from),
    do: ["  opt with some of its texts"] ++ Frames.indent(Enum.concat(ways)) ++ ["  end"]

  def lines(ways, {method, blocks}, from) do
    {lines, []} =
      Frames.lines(blocks, method, from, ways, fn _node, [way | rest] -> {way, rest} end)

    lines
  end

  def lines([first | others], of, from) do
    way = &Frames.indent(if &1 == [], do: ["  Note over #{from}: no effect known"], else: &1)

    ["  alt one of #{of} texts" | way.(first)] ++
      Enum.flat_map(others, &["  else" | way.(&1)]) ++ ["  end"]
  end

  defp alternatives(found, of) do
    by_text = for {i, item, texts, _} <- found, text <- texts, do: {text, {i, item}}
    by_text = Enum.group_by(by_text, &elem(&1, 0), &elem(&1, 1))

    0..(of - 1)
    |> Enum.map(&Map.get(by_text, &1, []))
    |> Enum.uniq()
    |> Enum.map(&Enum.map(&1, fn {_i, item} -> item end))
  end
end
