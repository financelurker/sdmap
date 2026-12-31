# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Fetched do
  @moduledoc """
  How far a method fetches the streams and publishers that it makes. Neither runs
  anything before something reads or subscribes to it:

      orders.stream().map(this::check);           // no order is checked
      orders.stream().map(this::check).toList();  // each is
      return Mono.fromCallable(this::load);       // the caller decides

  So each call says how far it fetches what it gets, from the last one back:
  `SdmapJavaArchive.Streams` for those of a stream, `SdmapJavaArchive.Publishers` for
  those of Reactor. What a method returns is fetched as far as its caller does, which
  `read/3` gets.

  Only what the code surely fetches counts: a call that is under a condition where the
  call that makes the stream is not, or that may get another one instead, leaves it open.
  """

  alias SdmapJavaArchive.{Held, Publishers, Streams}

  @typedoc """
  How far: `:all` of it, `:first`: it is started, and the first element fetched if it
  gives one, `:none`: nothing ever fetches it, or `nil`: not known.
  """
  @type fetched :: :all | :first | :none | nil

  @typedoc "Whether a function runs."
  @type runs :: :sure | :possible | :never

  @typedoc "What `read/3` needs of the nodes, for each question about what is returned."
  @type t :: %{
          optional(:inside?) => (map() -> boolean()),
          optional(:fetched) => %{non_neg_integer() => fetched()},
          optional(:lasting) => map(),
          nodes: [{map(), non_neg_integer()}],
          held: %{non_neg_integer() => Held.held()},
          safe: MapSet.t(non_neg_integer()),
          uses: %{non_neg_integer() => [{map(), non_neg_integer(), boolean()}]},
          choices: %{non_neg_integer() => non_neg_integer()}
        }

  @doc "Whether the method, by its key, gives a stream or a publisher."
  @spec lazy?(String.t()) :: boolean()
  def lazy?(key),
    do:
      key =~
        ~r/\)L(java\/util\/stream\/\w*Stream|reactor\/core\/publisher\/\w+|org\/reactivestreams\/Publisher);$/

  @doc "Prepares the nodes of a control flow, which hold what `held` says."
  @spec new([map()], %{non_neg_integer() => Held.held()}) :: t()
  def new(nodes, held) do
    indexed = Enum.with_index(nodes)

    {choices, _count} =
      for {node, i} <- indexed, reduce: {%{}, 0} do
        {choices, n} ->
          n = if node["kind"] == "decision", do: n + 1, else: n
          {Map.put(choices, i, n), n}
      end

    %{
      nodes: Enum.reverse(indexed),
      held: held,
      safe: safe(indexed),
      uses: uses(indexed),
      choices: choices
    }
  end

  # The nodes that use each node, with whether they surely get its value itself.
  defp uses(indexed) do
    for {node, i} <- indexed,
        values = [node["on"], node["value"] | List.wrap(node["from"])],
        used <- values |> Held.places() |> Enum.uniq(),
        reduce: %{} do
      uses ->
        use = {node, i, %{"node" => used} in values}
        Map.update(uses, used, [use], &[use | &1])
    end
  end

  # The nodes that give a publisher which does not fail.
  defp safe(indexed) do
    for {%{"method" => "reactor." <> _ = key} = node, i} <- indexed, reduce: MapSet.new() do
      safe -> if Publishers.safe?(key, on(node) in safe), do: MapSet.put(safe, i), else: safe
    end
  end

  @doc "The number of the node that gives the object which a call is made on, or `nil`."
  @spec on(map()) :: non_neg_integer() | nil
  def on(%{"on" => %{"node" => i}}), do: i
  def on(_node), do: nil

  @doc """
  How far each node that gives a stream or a publisher is fetched, by its number, if
  what the method returns is fetched as far as `returned`.
  """
  @spec read(t(), fetched()) :: %{non_neg_integer() => fetched()}
  def read(ctx, returned) do
    # What uses a value comes after it.
    for {%{"kind" => "call", "method" => key} = node, i} <- ctx.nodes,
        is_binary(key) and lazy?(key) and node["lambda"] != true,
        reduce: %{} do
      known -> Map.put(known, i, fetched(node, i, known, returned, ctx))
    end
  end

  defp fetched(node, i, known, returned, ctx) do
    case ctx.uses[i] do
      # A value that goes where the control flow does not show it is no use.
      nil -> if node["dropped"], do: :none
      uses -> uses |> Enum.map(&by(&1, i, known, returned, ctx)) |> most()
    end
  end

  @doc "The one that fetches most."
  @spec most([fetched()]) :: fetched()
  def most(several), do: Enum.find([:all, :first, nil, :none], &(&1 in several))

  defp by({node, at, itself?}, i, known, returned, ctx) do
    fetched = by(node, at, i, known, returned, ctx)
    surely? = itself? and at > i and ctx.choices[at] == ctx.choices[i]
    if fetched == :none or surely?, do: fetched
  end

  defp by(%{"kind" => "return"}, _at, _i, _known, returned, _ctx), do: returned

  defp by(%{"method" => key} = node, at, i, known, _returned, ctx) when is_binary(key) do
    cond do
      node["lambda"] == true -> nil
      Publishers.publisher?(key) -> by_publisher(key, on(node), i, known[at], ctx)
      not Streams.stream?(key) -> nil
      on(node) == i -> Streams.below(key, known[at], ctx.held[at])
      true -> Streams.beside(key, known[at])
    end
  end

  defp by(_node, _at, _i, _known, _returned, _ctx), do: nil

  defp by_publisher(key, i, i, fetched, _ctx), do: Publishers.below(key, fetched)

  defp by_publisher(key, on, _i, fetched, ctx),
    do: Publishers.beside(key, fetched, ctx.held[on], on in ctx.safe)
end
