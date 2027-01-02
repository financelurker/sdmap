# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.MethodRun do
  @moduledoc """
  How a method runs: of each of its steps when, how often, and beside what. Every output
  and query asks here, so that they all say the same.

  It puts together what the parts of the map's words tell, each read by a module of its own:
  the ways through the code (`SdmapReach.Flow`, `SdmapReach.Blocks`), what a chain runs for
  each of its elements (`SdmapReach.EachElement`) and what runs in parallel
  (`SdmapReach.Concurrent`).

  Everything here is a pure function of the method's attributes, and grows with its nodes and
  edges.
  """

  alias SdmapReach.{Blocks, Concurrent, EachElement, Flow, Order}
  alias SdmapSdk.{Element, Link}

  @typedoc """
  What is read of a method: its control flow for conditions or for decisions, the chains,
  and what runs in parallel in it.
  """
  @type t :: %{flow: Flow.t(), each: EachElement.t() | nil, parallel: Concurrent.t()}

  @typedoc """
  A step for `arrange/3`: where it starts and whether the method goes on beside it (as in
  `t:SdmapReach.Concurrent.step/1`), the node it stands at, which step it is, and what the
  caller makes of it. One that stands at several nodes comes once for each. The node is
  `nil` if the code does not tell it, and `:again` for one that only counts where the code
  has no blocks, because it is behind another step there.
  """
  @type step(item) ::
          {non_neg_integer() | nil, boolean(), {non_neg_integer() | nil | :again, term(), item}}

  @typedoc """
  The steps of a method as they run. What runs one after another stands in the
  `:blocks` of its code, by the node, and beside them in `:apart` what the code has no node
  for or never gets to, as far as the map tells. Without a node for any step, they are in a
  `:row`. In `:jumps`, the jumps of the code do not make blocks: the steps are in its order.
  The others are as in `t:SdmapReach.Concurrent.arranged/1`.
  """
  @type part(item) ::
          {:row | :apart | :jumps | :waits | :starts, [item]}
          | {:blocks, [Blocks.block()], %{non_neg_integer() => [item]}}
          | {:parallel, [{:task | :several | :rest, [part(item)]}]}

  @doc """
  Reads a method for `condition/3`. With `:decisions`, its flow is for `dependence/2` and
  `SdmapReach.Flow.decision/2` instead.
  """
  @spec read(Element.t(), :conditions | :decisions) :: t()
  def read(%Element{attributes: attributes}, what \\ :conditions) do
    flow = attributes["control_flow"]

    %{
      flow: if(what == :conditions, do: Flow.read(flow), else: Flow.analyze(flow)),
      each: EachElement.read(attributes),
      parallel: Concurrent.read(flow)
    }
  end

  @doc """
  When any of `nodes` runs (`SdmapReach.Flow.condition/2`), and for which elements of a
  chain. With `surely?`, it runs for them whatever the code that the method calls does.
  """
  @spec condition(t(), [non_neg_integer()], boolean()) :: Flow.condition()
  def condition(read, nodes, surely? \\ false) do
    case {Flow.condition(read.flow, nodes), EachElement.words(read.each, nodes, surely?)} do
      {condition, []} -> condition
      {nil, _each} -> nil
      {:always, each} -> each
      {conditions, each} -> conditions ++ each
    end
  end

  # A use of these without a place in the code belongs to the method as a whole (a
  # repository method and its table), so it happens when the method runs.
  @whole_method ["reads", "writes", "requires"]
  @fails "if it fails"

  @doc """
  The nodes at which `method` uses a contract by `link` (`SdmapReach.Flow.uses/2`), sorted, and when.
  Without a node, a request or message may happen anywhere in the method, unless it is
  abstract (a declarative client such as a Feign method) or the framework sends it once
  the method is over: if it fails, unless it always does, or whenever it returns (at which
  `return` it does so may be unknown). `surely?` is as in `condition/3`.
  """
  @spec use(t(), Link.t(), Element.t(), boolean()) :: {[non_neg_integer()], Flow.condition()}
  def use(read, link, method, surely? \\ false) do
    nodes = read.flow |> Flow.uses(link) |> Enum.concat() |> Enum.sort()
    {nodes, if(nodes == [], do: whole(link, method), else: condition(read, nodes, surely?))}
  end

  defp whole(link, method) do
    case Order.after_method(link) do
      nil -> if of_method?(link, method), do: :always
      "after_throwing" -> if Link.possible?(link), do: [@fails], else: :always
      _returned -> if link.attributes["lines"] == nil, do: :always
    end
  end

  defp of_method?(link, method),
    do: link.type in @whole_method or "abstract" in List.wrap(method.attributes["access"])

  @doc """
  What any of `nodes` depends on (`SdmapReach.Flow.dependence/2`), and then the rounds of a
  chain that it runs in, as `{:each, id, what}` (`t:SdmapReach.EachElement.round/0`).
  """
  @spec dependence(t(), [non_neg_integer()]) ::
          [tuple() | {:each, term(), map() | :present | :kept | :absent}] | nil
  def dependence(read, nodes) do
    on = Flow.dependence(read.flow, nodes)
    on && on ++ for {id, what} <- EachElement.rounds(read.each, nodes), do: {:each, id, what}
  end

  @doc """
  Whether any of `nodes` may run again and again each time the method does.
  """
  @spec repeated?(Element.t(), [non_neg_integer()]) :: boolean()
  def repeated?(method, nodes),
    do: (Blocks.of(method, nodes) || []) |> Blocks.repeated() |> Enum.any?()

  @doc """
  The `steps` of a method, in the order of its code, as they run. `parallel` is what
  `SdmapReach.Concurrent.read/1` gives for it.
  """
  @spec arrange(Element.t() | nil, Concurrent.t(), [step(item)]) :: [part(item)]
        when item: term()
  def arrange(method, parallel, steps) do
    nodes = for {_from, _beside?, {node, _, _}} when is_integer(node) <- steps, do: node
    code = if nodes != [], do: Blocks.code(method, nodes)
    steps |> Concurrent.arrange(parallel) |> parts(code)
  end

  defp parts(steps, code) do
    steps
    |> Enum.chunk_by(&match?({:step, _}, &1))
    |> Enum.flat_map(fn
      [{:step, _} | _] = steps -> steps |> Enum.map(&elem(&1, 1)) |> in_blocks(code)
      others -> Enum.map(others, &beside(&1, code))
    end)
  end

  defp beside({:parallel, parts}, code),
    do: {:parallel, for({kind, steps} <- parts, do: {kind, parts(steps, code)})}

  defp beside({note, places}, _code), do: {note, items(places)}

  defp in_blocks(places, code) do
    nodes = for {node, _, _} when is_integer(node) <- places, uniq: true, do: node

    case nodes != [] && code && Blocks.of(code, nodes) do
      false -> [{:row, items(places)}]
      nil -> [{:jumps, items(places)}]
      blocks -> in_blocks(places, blocks, blocks |> Blocks.nodes() |> MapSet.new())
    end
  end

  defp in_blocks(places, blocks, shown) do
    {placed, others} = Enum.split_with(places, fn {node, _, _} -> node in shown end)
    # A step that has a place needs none where the code never runs.
    drawn = MapSet.new(placed, &elem(&1, 1))
    left_out? = fn {node, step, _} -> node == :again or (node not in shown and step in drawn) end
    first = Enum.take_while(places, fn {node, _, _} -> node not in shown end)
    last = Enum.drop(others, length(first))
    at = Enum.group_by(placed, &elem(&1, 0), &elem(&1, 2))

    apart = fn places ->
      case places |> Enum.reject(left_out?) |> items() do
        [] -> []
        items -> [{:apart, items}]
      end
    end

    apart.(first) ++ [{:blocks, blocks, at} | apart.(last)]
  end

  defp items(places), do: places |> Enum.uniq_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 2))
end
