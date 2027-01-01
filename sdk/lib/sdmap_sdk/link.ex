# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Link do
  @moduledoc "A link between two elements of the map, as defined in the specification's data model."

  @enforce_keys [:type, :from, :to]
  defstruct [:type, :from, :to, attributes: %{}]

  @type t :: %__MODULE__{
          type: String.t(),
          from: SdmapSpec.Id.t(),
          to: SdmapSpec.Id.t(),
          attributes: map()
        }

  @doc "Creates a link from the element `from` to the element `to`."
  @spec new(String.t(), SdmapSpec.Id.t(), SdmapSpec.Id.t(), map()) :: t()
  def new(type, from, to, attributes \\ %{}),
    do: %__MODULE__{type: type, from: from, to: to, attributes: attributes}

  @typedoc """
  Where in a method a link was found: the source line of a call and the
  number of its `call` node in the `control_flow`, each `nil` if unknown,
  and, if the call does not do it each time it runs, its choice.
  """
  @type place ::
          {pos_integer() | nil, non_neg_integer() | nil}
          | {pos_integer() | nil, non_neg_integer() | nil, choice()}

  @typedoc """
  What a call has to do with a link if it takes one of several texts each
  time it runs, such as `db.update(paid ? a : b)`: `:possible`, or, where
  one text leads to this link and another one to others instead, the name of
  the choice, the numbers (from `0`) of the texts that lead to this link, each
  with the node of the call that makes the text or the constant that a caller gives for it
  if that is known (`given` of a choice, for one text), and how many texts there are.
  """
  @type choice :: :possible | {String.t(), [text()], pos_integer()}
  @type text ::
          non_neg_integer()
          | {non_neg_integer(), node :: non_neg_integer()}
          | {non_neg_integer(), map()}

  @doc """
  The attributes with the source `lines` of all `places` a link was found
  at, as far as they are known, their `nodes` if all are known, and the
  `choices` at these nodes. If no node has it each time, `runs` is
  `possible`.

      iex> SdmapSdk.Link.put_places(%{}, [{12, 4}, {7, 1}, {12, 5}])
      %{"lines" => [7, 12], "nodes" => [1, 4, 5]}

      iex> SdmapSdk.Link.put_places(%{}, [{12, 4}, {7, nil}])
      %{"lines" => [7, 12]}

      iex> SdmapSdk.Link.put_places(%{}, [{12, 4, {"c0", [1], 2}}])
      %{
        "lines" => [12],
        "nodes" => [4],
        "choices" => [%{"node" => 4, "choice" => "c0", "texts" => [1], "of" => 2}],
        "runs" => "possible"
      }

      iex> made = &SdmapSdk.Link.put_places(%{}, [{12, 4, {"c0", [&1], 3}}])
      iex> SdmapSdk.Link.join_places(%{}, [made.({1, 2}), made.({0, 3})])["choices"]
      [%{"node" => 4, "choice" => "c0", "texts" => [0, 1], "of" => 3, "made_at" => [3, 2]}]
  """
  @spec put_places(map(), [place()]) :: map()
  def put_places(attributes, places) do
    lines = for place <- places, line = elem(place, 0), line != nil, do: line
    nodes = Enum.map(places, &elem(&1, 1))
    known = if nil in nodes, do: [], else: places
    attributes = put_numbers(attributes, lines, if(known == [], do: [], else: nodes))
    put_choices(attributes, Enum.map(known, &{elem(&1, 1), choice(&1)}))
  end

  defp choice({_line, _node}), do: nil
  defp choice({_line, _node, choice}), do: choice

  @doc """
  The attributes with the `lines`, `nodes` and `choices` of a link that
  stands for all that `found`, the attributes of several links, do: `nodes`
  only if each of them has some, and `synchronous: false` only if each of
  them has it.

      iex> later = %{"lines" => [3], "nodes" => [1], "synchronous" => false}
      iex> SdmapSdk.Link.join_places(%{}, [later, later])
      %{"lines" => [3], "nodes" => [1], "synchronous" => false}
      iex> SdmapSdk.Link.join_places(%{}, [later, %{"lines" => [5], "nodes" => [2]}])
      %{"lines" => [3, 5], "nodes" => [1, 2]}
  """
  @spec join_places(map(), [map()]) :: map()
  def join_places(attributes, found) do
    known = if Enum.all?(found, &is_map_key(&1, "nodes")), do: found, else: []
    attributes = put_numbers(attributes, numbers(found, "lines"), numbers(known, "nodes"))

    attributes =
      put_choices(
        attributes,
        Enum.flat_map(known, &chosen(&1, Enum.any?(known, fn a -> a["choices"] end)))
      )

    if found != [] and Enum.all?(found, &(&1["synchronous"] == false)),
      do: Map.put(attributes, "synchronous", false),
      else: attributes
  end

  defp numbers(found, key), do: Enum.flat_map(found, &Map.get(&1, key, []))

  defp put_numbers(attributes, lines, nodes) do
    for {key, [_ | _] = numbers} <- [{"lines", lines}, {"nodes", nodes}],
        into: Map.drop(attributes, ["lines", "nodes"]),
        do: {key, numbers |> Enum.sort() |> Enum.dedup()}
  end

  # The nodes of a link, each with its choice there, `nil` if it has the
  # link each time.
  defp chosen(%{"nodes" => nodes} = attributes, choices?) do
    choices = Enum.group_by(attributes["choices"] || [], & &1["node"])
    others = if choices? and attributes["runs"] == "possible", do: :possible

    for node <- nodes, choice <- Map.get(choices, node, [%{}]) do
      case choice do
        %{"choice" => set, "texts" => texts, "of" => of} ->
          {node, {set, told(texts, choice), of}}

        %{"node" => _} ->
          {node, :possible}

        _ ->
          {node, others}
      end
    end
  end

  # The texts of a choice, each with what tells it.
  defp told(texts, %{"made_at" => made_at}), do: Enum.zip(texts, made_at)

  defp told(texts, %{"given" => %{"in" => constants} = given}),
    do: Enum.zip(texts, Enum.map(constants, &%{given | "in" => [&1]}))

  defp told(texts, _choice), do: texts

  # Without a choice at any node, the attributes stay as they are.
  defp put_choices(attributes, nodes) do
    if Enum.all?(nodes, &match?({_node, nil}, &1)) do
      attributes
    else
      nodes = Enum.group_by(nodes, &elem(&1, 0), &elem(&1, 1))
      choices = for {node, choices} <- Enum.sort(nodes), do: {node, joined(choices)}
      possible? = Enum.all?(choices, &(elem(&1, 1) != []))

      listed = for {node, choices} <- choices, choice <- choices, do: listed(node, choice)
      attributes = Map.drop(attributes, ["choices", "runs"])
      attributes = if listed == [], do: attributes, else: Map.put(attributes, "choices", listed)
      if possible?, do: Map.put(attributes, "runs", "possible"), else: attributes
    end
  end

  defp listed(node, :possible), do: %{"node" => node}

  defp listed(node, {set, texts, of}) do
    numbers = Enum.map(texts, &with({number, _} <- &1, do: number))
    choice = %{"node" => node, "choice" => set, "texts" => numbers, "of" => of}
    told_by = for {_, by} <- texts, do: by

    cond do
      length(told_by) != length(texts) ->
        choice

      Enum.all?(told_by, &is_integer/1) ->
        Map.put(choice, "made_at", told_by)

      match?([%{"tests" => _}], told_by |> Enum.uniq_by(&(is_map(&1) and &1["tests"]))) ->
        Map.put(choice, "given", %{hd(told_by) | "in" => Enum.flat_map(told_by, & &1["in"])})

      true ->
        choice
    end
  end

  # The choices at one node, none if a call there has the link each time:
  # also if each text of a choice leads to it.
  defp joined(choices) do
    sets =
      for {{set, of}, texts} <-
            choices
            |> Enum.filter(&is_tuple/1)
            |> Enum.group_by(fn {set, _, of} -> {set, of} end, &elem(&1, 1)),
          do: {set, texts |> Enum.concat() |> Enum.uniq() |> Enum.sort() |> each_once(), of}

    cond do
      nil in choices or Enum.any?(sets, fn {_, texts, of} -> length(texts) == of end) -> []
      sets == [] -> [:possible]
      true -> Enum.sort(sets)
    end
  end

  # A text that several things tell, or one that nothing tells, has none of them here: what
  # told the others would then not decide the choice.
  defp each_once(texts) do
    numbers =
      texts |> Enum.map(&with({number, _} <- &1, do: number)) |> Enum.uniq() |> Enum.sort()

    told? = length(numbers) == length(texts) and Enum.all?(texts, &is_tuple/1)
    if told?, do: texts, else: numbers
  end

  @doc """
  Whether a link says that what it stands for only possibly holds: found by a
  heuristic (`heuristic`), or it may run or not (`runs: possible`).

      iex> link = SdmapSdk.Link.new("calls", "a", "b", %{"heuristic" => true})
      iex> SdmapSdk.Link.possible?(link)
      true
  """
  @spec possible?(t()) :: boolean()
  def possible?(%__MODULE__{attributes: a}),
    do: a["heuristic"] == true or a["runs"] == "possible"

  @doc "The sort key of a link in a map: `from`, then `type`, then `to`."
  @spec sort_key(t()) :: {String.t(), String.t(), String.t()}
  def sort_key(%__MODULE__{from: from, type: type, to: to}), do: {from, type, to}

  @doc "The link as a JSON object of the specification, with string keys."
  @spec to_json(t()) :: map()
  def to_json(%__MODULE__{} = l),
    do: %{"type" => l.type, "from" => l.from, "to" => l.to, "attributes" => l.attributes}
end
