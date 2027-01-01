# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Conditional do
  @moduledoc """
  Which lambdas and method references of a method surely run, which may not, and which
  never do, although the method gives them to code that runs them.

  Three questions decide it for `Optional`, collections, streams and the publishers of
  Reactor alike:

    * **Is there an element?** `Optional.of(order).ifPresent(λ)` has one,
      `Optional.empty()` none (`SdmapJavaArchive.Held`).
    * **Is it still there?** `tasks.add(λ); tasks.clear(); tasks.forEach(Runnable::run)`
      runs nothing (`SdmapJavaArchive.Lasting`).
    * **Does something fetch it?** `stream.map(λ)` runs nothing before `toList()`, and
      `Mono.fromRunnable(λ)` nothing before `block()` (`SdmapJavaArchive.Fetched`).

  Where the method does not show it, such as for the rows of a database, for a parameter,
  or behind a `filter`, the lambda may run or not. One that a method gives back in a stream
  or a publisher runs only where the caller uses that (`{:used, …}`).

  A lambda that the method also uses in another way counts as run. One that a library outside
  the JDK gets may not run, unless it is known that it does
  (`SdmapJavaArchive.Callbacks`, for tasks `SdmapJavaArchive.Concurrent`). What a method of the
  source does with one is not asked here: `inside?` tells which nodes call one.
  """

  alias SdmapJavaArchive.{
    Callbacks,
    Concurrent,
    Fetched,
    Held,
    Lasting,
    Later,
    Publishers,
    Streams
  }

  # What gives an object that calls the lambda when something else uses it.
  @holding ~r/^java\.util\.Comparator#|^java\.util\.stream\.Collectors#/

  @typedoc "Whether a node calls a method of the source."
  @type inside :: (map() -> boolean())

  @typedoc """
  Whether a lambda runs. `{:used, how}`: only if the caller of the method uses what that
  returns, and then surely if it starts it (`:first`) or fetches it whole (`:all`), or only
  possibly (`nil`).
  """
  @type runs :: Fetched.runs() | {:used, :first | :all | nil}

  @typedoc """
  How far something is fetched where the caller of the method leaves alone what that returns,
  where it starts it, and where it fetches it whole.
  """
  @type by_use :: {Fetched.fetched(), Fetched.fetched(), Fetched.fetched()}

  @doc """
  Whether each lambda of a control flow runs, by the number of its node, and
  how far each stream and publisher is fetched that a call or a lambda gives (`results`).
  `returned` says what methods and lambdas return.
  """
  @spec read(map(), inside(), Held.returned()) :: %{
          lambdas: %{non_neg_integer() => runs()},
          results: %{non_neg_integer() => by_use()}
        }
  def read(%{"nodes" => nodes} = flow, inside?, returned \\ fn _node -> nil end) do
    lambda? = Enum.any?(nodes, &(&1["lambda"] == true))
    lazy? = Enum.any?(nodes, &(is_binary(&1["method"]) and Fetched.lazy?(&1["method"])))

    if lambda? or lazy?,
      do:
        nodes
        |> Fetched.new(Held.read(nodes, returned))
        |> Map.put(:lasting, if(lambda?, do: Lasting.read(flow), else: %{}))
        |> decided(inside?),
      else: %{lambdas: %{}, results: %{}}
  end

  defp decided(ctx, inside?) do
    ctx = Map.put(ctx, :inside?, inside?)
    [first | _] = all = for returned <- by_use(ctx), do: of(ctx, returned)

    {none, start, whole} =
      if match?([_], all), do: {first, first, first}, else: List.to_tuple(all)

    %{
      lambdas:
        Map.new(none.lambdas, fn {i, runs} ->
          {i, together(runs, start.lambdas[i], whole.lambdas[i])}
        end),
      results:
        Map.new(none.results, fn {i, fetched} ->
          {i, {fetched, start.results[i], whole.results[i]}}
        end)
    }
  end

  # What the caller may do with the result, where that makes a difference.
  defp by_use(ctx) do
    lazy =
      for {%{"kind" => "call", "method" => key}, i} when is_binary(key) <- ctx.nodes,
          Fetched.lazy?(key),
          into: MapSet.new(),
          do: i

    returns? =
      Enum.any?(ctx.nodes, fn {node, _i} ->
        node["kind"] == "return" and Enum.any?(Held.places(node["value"]), &(&1 in lazy))
      end)

    if returns?, do: [:none, :first, :all], else: [nil]
  end

  defp together(runs, runs, runs), do: runs
  defp together(:never, :sure, _whole), do: {:used, :first}
  defp together(:never, _start, :sure), do: {:used, :all}
  defp together(:never, _start, _whole), do: {:used, nil}
  defp together(:sure, _start, _whole), do: :sure
  defp together(_none, _start, _whole), do: :possible

  @doc "The numbers of the nodes that make a lambda which may not run."
  @spec lambdas(map(), inside()) :: MapSet.t(non_neg_integer())
  def lambdas(flow, inside?) do
    for {i, runs} <- read(flow, inside?).lambdas, runs != :sure, into: MapSet.new(), do: i
  end

  @doc """
  The keys of the methods that only lambdas name which may not run (`lambdas`), or that the
  method just keeps (`kept`).
  """
  @spec methods([map()], MapSet.t(non_neg_integer())) :: MapSet.t(String.t())
  def methods(nodes, lambdas) do
    {maybe, sure} =
      for({%{"method" => key} = node, i} <- Enum.with_index(nodes), do: {key, node["kept"], i})
      |> Enum.split_with(fn {_key, kept, i} -> kept == true or i in lambdas end)

    MapSet.difference(MapSet.new(maybe, &elem(&1, 0)), MapSet.new(sure, &elem(&1, 0)))
  end

  defp of(ctx, returned) do
    ctx = Map.put(ctx, :fetched, Fetched.read(ctx, returned))

    # What uses a value comes after it.
    calls =
      for {%{"kind" => "call"}, i} <- ctx.nodes, reduce: %{} do
        calls -> Map.put(calls, i, runs(ctx.uses[i], i, calls, ctx))
      end

    lambdas = for {%{"lambda" => true} = node, i} <- ctx.nodes, do: {node, i}

    %{
      lambdas: Map.new(lambdas, fn {_node, i} -> {i, calls[i]} end),
      results:
        for({%{"method" => key}, i} <- lambdas, Fetched.lazy?(key), into: ctx.fetched) do
          {i, for(use <- ctx.uses[i] || [], do: inside(use, i, ctx)) |> result()}
        end
    }
  end

  defp result([]), do: nil
  defp result(several), do: Fetched.most(several)

  # How far a call fetches what the lambda `i` that it gets returns.
  defp inside({%{"method" => key, "from" => [%{"node" => i} | _]}, at, true}, i, ctx) do
    cond do
      Publishers.publisher?(key) -> Publishers.inside(key, ctx.fetched[at])
      Streams.stream?(key) -> Streams.inside(key, ctx.fetched[at])
      true -> nil
    end
  end

  defp inside(_use, _i, _ctx), do: nil

  defp runs(nil, _i, _calls, _ctx), do: :sure

  defp runs(uses, i, calls, ctx) do
    several = for use <- uses, runs <- run(use, i, calls, ctx), do: runs

    cond do
      :sure in several -> :sure
      Enum.all?(several, &(&1 == :never)) -> :never
      true -> :possible
    end
  end

  # Whether a node that uses node `i` runs it: a call, for each argument that it is.
  defp run({%{"kind" => kind, "method" => key} = node, at, _itself?}, i, calls, ctx)
       when kind in ["call", "create"] and is_binary(key) do
    value = %{"node" => i}
    at_arguments = for {^value, n} <- Enum.with_index(List.wrap(node["from"])), do: n

    cond do
      node["lambda"] == true or node["on"] == value -> [:sure]
      at_arguments != [] -> for(n <- at_arguments, do: given(node, at, n, calls, ctx))
      Enum.any?([node["on"] | List.wrap(node["from"])], &one_of?(&1, value)) -> [:possible]
      true -> [:sure]
    end
  end

  defp run(_use, _i, _calls, _ctx), do: [:sure]

  # One of the values that a variable may have: `(late ? this::first : this::second).run()`.
  defp one_of?(%{"one_of" => values}, value), do: value in values
  defp one_of?(_value, _one), do: false

  defp given(_node, at, _n, _calls, %{lasting: lasting}) when is_map_key(lasting, at),
    do: if(lasting[at] == :gone, do: :never, else: :possible)

  defp given(%{"method" => "java." <> _ = key} = node, at, n, calls, ctx),
    do: jdk(Later.only_on(key, n), node, at, n, calls, ctx)

  defp given(%{"method" => key} = node, at, n, _calls, ctx) do
    on = Fetched.on(node)

    cond do
      Publishers.publisher?(key) ->
        Publishers.runs(key, n, ctx.fetched[at], {ctx.held[on], on in ctx.safe})

      ctx.inside?.(node) or Callbacks.runs?(key, n) or Concurrent.runs?(key, n) ->
        :sure

      true ->
        :possible
    end
  end

  defp jdk(on, _node, _at, _n, _calls, _ctx) when on in [:logged, :rejected], do: :possible

  defp jdk(:error, node, _at, _n, _calls, ctx),
    do: if(Held.of(node["on"], ctx.held) == :failed, do: :sure, else: :possible)

  defp jdk(on, %{"method" => key} = node, at, _n, calls, ctx) when on in [nil, :result] do
    cond do
      on == :result and Held.of(node["on"], ctx.held) == :failed -> :never
      Streams.stream?(key) -> if Streams.reads?(key, ctx.fetched[at]), do: :sure, else: :possible
      key =~ @holding -> Map.get(calls, at, :sure)
      true -> :sure
    end
  end

  defp jdk(on, %{"method" => key} = node, at, n, _calls, ctx) do
    held = Held.of(node["on"] || hd(node["from"]), ctx.held)
    fetched = ctx.fetched[at]

    cond do
      Streams.operator?(key) and fetched == :none -> :never
      # A collector, which something else reads a stream with.
      key =~ @holding -> :possible
      Streams.stream?(key) and not Streams.reads?(key, fetched) -> :possible
      true -> for_held(on, held, node, n)
    end
  end

  defp for_held(:absent, held, node, _n) do
    cond do
      held == :none or node["from"] |> hd() == %{"constant" => "null"} -> :sure
      held == nil or is_tuple(held) -> :possible
      held == :value and key_of(node) =~ "Optional" -> :possible
      true -> :never
    end
  end

  defp for_held(:key, held, node, _n),
    do: if(held == :none and key_of(node) == "computeIfAbsent", do: :sure, else: :possible)

  # What combines two results of a stream does so only if it is read in parallel.
  defp for_held(:several, held, node, n) do
    case held do
      _ when n == 2 -> :possible
      :several -> :sure
      held when held in [:none, :one] -> if(node["on"], do: :never, else: :possible)
      _ -> :possible
    end
  end

  defp for_held(_present, :none, _node, _n), do: :never
  # What makes a stream itself, such as `generate`.
  defp for_held(:elements, _held, %{"on" => nil}, _n), do: :possible
  defp for_held(_present, held, _node, _n), do: if(Held.filled?(held), do: :sure, else: :possible)

  defp key_of(%{"method" => key}), do: Held.name(key)
end
