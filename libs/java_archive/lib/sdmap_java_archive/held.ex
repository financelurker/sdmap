# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Held do
  @moduledoc """
  What the values of a method hold, as far as the method shows it: none, one or
  several elements, or a value that is not `null`.

      Optional.of(order)                   // one
      List.of(first, second).stream()      // several
      Stream.of(order).filter(this::open)  // not known

  `Optional`, collections, streams and the publishers of Reactor all hold elements,
  and most of their methods hand on what they hold. So one table says what the
  methods of all of them do with it. A `CompletableFuture` whose code always throws
  has failed, as have those that wait for its result. What the functions that they get return, and
  what methods of the source return, is asked for (`returned`).

  Each node is read once, after those whose values it uses.
  """

  alias SdmapJavaArchive.{Descriptor, Later}

  @typedoc """
  What a value holds: `:none`, `:one`, `:several` (two or more), `:some` (at least
  one), or `:value`: it is not `null`, and what it holds, if anything, is not known.
  `nil`: not known at all. `{:parameter, n}` is what the method got. `:failed`: a future
  that surely fails, or what code gives that always throws.
  """
  @type held ::
          :none
          | :one
          | :several
          | :some
          | :value
          | :failed
          | {:parameter, non_neg_integer()}
          | nil

  @typedoc "What the method that a node calls, or the code of a lambda, returns."
  @type returned :: (map() -> held())

  @filled [:one, :several, :some]
  @holder ~r/^(java\.util\.(stream\.|Optional|Collection|List|Set|Map|Arrays|Iterable|Iterator|Queue|Deque)|reactor\.core\.publisher\.(Mono|Flux)#)/
  @value ~r/^java\.lang\.(String|Boolean|Byte|Character|Double|Float|Integer|Long|Short)#/
  @new ~r/^java\.util\.(\w+\.)*\w*(List|Set|Map|Queue|Deque)$/

  # What gives as many elements as it gets.
  @same ~w(asDoubleStream asLongStream boxed cache doFinally doFirst doOnEach doOnNext
           doOnSubscribe doOnSuccess doOnTerminate entrySet keySet log map mapToDouble mapToInt
           mapToLong mapToObj parallel parallelStream peek publishOn sequential sorted stream
           subscribeOn toList unordered values)
  # What gives at least one element if it gets any.
  @fewer ~w(distinct)
  # What gives one element if it gets any.
  @first ~w(average findAny findFirst last max min next reduce)
  # What gives an element in any case.
  @gives ~w(collectList count defaultIfEmpty hasElement hasElements thenReturn)
  # What gives what its function returns, for each element that it gets.
  @each ~w(concatMap flatMap flatMapMany flatMapSequential)
  # What gives a future that fails if the one that it is called on does.
  @keeps ~w(copy minimalCompletionStage orTimeout toCompletableFuture whenComplete
            whenCompleteAsync)
  # What gives what its function returns.
  @made ~w(defer fromCallable fromSupplier)

  @doc "What each node gives, by its number."
  @spec read([map()], returned()) :: %{non_neg_integer() => held()}
  def read(nodes, returned) do
    ctx = %{nodes: List.to_tuple(nodes), returned: returned, used: used(nodes)}

    for {%{"kind" => kind} = node, i} when kind in ["call", "create"] <- Enum.with_index(nodes),
        reduce: %{} do
      known -> if held = given(node, i, known, ctx), do: Map.put(known, i, held), else: known
    end
  end

  @doc "What a method with the nodes, which hold what `known` says, returns."
  @spec returned([map()], %{non_neg_integer() => held()}) :: held()
  def returned(nodes, known) do
    case for(%{"kind" => "return"} = n <- nodes, do: of(n["value"], known)) do
      [] -> if Enum.any?(nodes, &(&1["kind"] == "throw")), do: :failed
      several -> either(several)
    end
  end

  @doc "What a value holds."
  @spec of(term(), %{non_neg_integer() => held()}) :: held()
  def of(%{"node" => i}, known), do: known[i]
  def of(%{"parameter" => n}, _known), do: {:parameter, n}
  def of(%{"constant" => "null"}, _known), do: nil
  def of(%{"constant" => _}, _known), do: :value
  def of(%{"this" => true}, _known), do: :value
  def of(%{"one_of" => values}, known), do: values |> Enum.map(&of(&1, known)) |> either()
  def of(_value, _known), do: nil

  @doc "Whether there surely is an element."
  @spec filled?(held()) :: boolean()
  def filled?(held), do: held in @filled

  defp either(several) do
    case Enum.uniq(several) do
      [one] -> one
      held -> if Enum.all?(held, &filled?/1), do: :some, else: some_value(held)
    end
  end

  defp some_value(held),
    do: if(Enum.any?(held, &(&1 == nil or is_tuple(&1))), do: nil, else: :value)

  # The nodes that more than one node uses.
  defp used(nodes) do
    for node <- nodes,
        i <- [node["on"], node["value"], node["from"]] |> places() |> Enum.uniq() do
      i
    end
    |> Enum.frequencies()
  end

  @doc "The numbers of the nodes that give a value, or that it is made of."
  @spec places(term()) :: [non_neg_integer()]
  def places(values) when is_list(values), do: Enum.flat_map(values, &places/1)
  def places(%{"node" => i}), do: [i]
  def places(%{"one_of" => values}), do: places(values)
  def places(%{"computed" => values}), do: places(values)
  def places(_value), do: []

  # A new collection is empty as long as nothing but the one call uses it.
  defp given(%{"kind" => "create", "class" => class} = node, i, _known, ctx),
    do: if(empty?(node) and class =~ @new and ctx.used[i] == 1, do: :none, else: :value)

  defp given(%{"lambda" => true}, _i, _known, _ctx), do: :value

  defp given(%{"method" => key} = node, _i, known, ctx) when is_binary(key) do
    cond do
      key =~ @holder -> holder(name(key), node, known, ctx)
      Later.future?(key) -> future(name(key), node, known, ctx)
      key =~ @value -> :value
      true -> with({:parameter, _} <- ctx.returned.(node), do: nil)
    end
  end

  defp given(_node, _i, _known, _ctx), do: nil

  # The future of a call: whether it has surely failed.
  defp future(name, node, known, ctx) do
    failed? =
      cond do
        name == "failedFuture" ->
          true

        name in ~w(runAsync supplyAsync) ->
          code(node, ctx) == :failed

        name in @keeps or Later.only_on(node["method"], 0) == :result ->
          of(node["on"], known) == :failed

        true ->
          false
      end

    if failed?, do: :failed
  end

  @doc "The name of a method, by its key."
  @spec name(String.t()) :: String.t()
  def name(key), do: key |> String.split(["#", "("]) |> Enum.at(1)

  defp holder(name, %{"on" => on} = node, known, ctx) when on != nil,
    do: handed(name, of(on, known), node, known, ctx)

  defp holder(name, node, known, ctx), do: made(name, node, known, ctx)

  # What a method gives that is made on something that `held` says.
  defp handed("map", held, %{"method" => "java.util.Optional" <> _} = node, known, ctx) do
    cond do
      held == :none -> :none
      filled?(held) and function(node, known, ctx) != nil -> :one
      true -> nil
    end
  end

  defp handed(name, held, _node, _known, _ctx) when name in @same,
    do: if(held in [:none | @filled], do: held)

  defp handed(name, held, _node, _known, _ctx) when name in @fewer do
    case held do
      :several -> :some
      held when held in [:none, :one, :some] -> held
      _ -> nil
    end
  end

  # `reduce` with a start gives a value, not an `Optional`.
  defp handed(name, held, node, _known, _ctx) when name in @first do
    cond do
      name == "reduce" and parameters(node["method"]) != 1 -> nil
      filled?(held) -> :one
      held == :none -> :none
      true -> nil
    end
  end

  defp handed(name, _held, _node, _known, _ctx) when name in @gives, do: :one

  defp handed(name, held, node, known, ctx) when name in @each do
    case {held, function(node, known, ctx)} do
      {:none, _} -> :none
      {:one, inner} when inner in [:none | @filled] -> inner
      {held, inner} when held in @filled -> if filled?(inner), do: :some
      _ -> nil
    end
  end

  defp handed("filter", :none, _node, _known, _ctx), do: :none

  defp handed(name, held, node, known, ctx) when name in ~w(or switchIfEmpty) do
    other =
      if name == "or", do: function(node, known, ctx), else: first(node, known)

    cond do
      held == :none -> other
      filled?(held) -> held
      filled?(other) -> :some
      true -> nil
    end
  end

  defp handed(name, _held, node, known, _ctx) when name in ~w(then thenMany),
    do: if(parameters(node["method"]) == 0, do: :none, else: first(node, known))

  defp handed("limit", held, node, _known, _ctx) do
    case {number(node, 0), held} do
      {"0", _} -> :none
      {_, :none} -> :none
      {"1", held} when held in @filled -> :one
      {n, held} when is_binary(n) and held in @filled -> held
      _ -> nil
    end
  end

  defp handed(_name, _held, _node, _known, _ctx), do: nil

  # What a method makes from its arguments.
  defp made(name, _node, _known, _ctx) when name in ~w(empty emptyList emptyMap emptySet),
    do: :none

  defp made("ofNullable", node, known, _ctx), do: maybe(node, known)
  defp made("justOrEmpty", node, known, _ctx), do: maybe(node, known)
  defp made("fromRunnable", _node, _known, _ctx), do: :none
  defp made("generate", _node, _known, _ctx), do: :several
  defp made("iterate", node, _, _), do: if(parameters(node["method"]) == 2, do: :several)

  defp made(name, node, known, ctx) when name in @made do
    case {name, function(node, known, ctx)} do
      {"defer", inner} -> if inner in [:none | @filled], do: inner
      {_, inner} -> if inner != nil, do: :one
    end
  end

  defp made(name, node, _known, _ctx) when name in ~w(range rangeClosed) do
    with from when is_binary(from) <- number(node, 0),
         to when is_binary(to) <- number(node, 1),
         do: count(name, node["method"], String.to_integer(from), String.to_integer(to))
  end

  defp made(name, node, _known, _ctx) when name in ~w(asList just of singleton singletonList),
    do: elements(node["method"], List.wrap(node["from"]))

  defp made(_name, _node, _known, _ctx), do: nil

  # A `Flux` counts from a number, a stream up to one.
  defp count(_name, "reactor." <> _, _from, count), do: held(count)
  defp count("range", _key, from, to), do: held(to - from)
  defp count("rangeClosed", _key, from, to), do: held(to - from + 1)

  defp held(n) when n <= 0, do: :none
  defp held(1), do: :one
  defp held(_n), do: :several

  # The elements that a method gets as its arguments, or in an array, if the method
  # shows them. A value that is computed from others has each once.
  defp elements(key, from) do
    case {from, key =~ ~r/#\w+\(\[/} do
      {[%{"computed" => []}], _} -> :none
      {[%{"computed" => [_]}], _} -> :some
      {[%{"computed" => _}], _} -> :several
      {_, true} -> nil
      _ -> with(n when is_integer(n) <- parameters(key), do: held(entries(key, n)))
    end
  end

  defp entries(key, n), do: if(key =~ "Map#", do: div(n, 2), else: n)

  # A new object that is made without anything.
  defp empty?(node), do: is_binary(node["method"]) and parameters(node["method"]) == 0

  defp parameters(key) do
    with [_name, descriptor] <- String.split(key, "(", parts: 2),
         {:ok, {parameters, _returned}} <- Descriptor.method("(" <> descriptor) do
      length(parameters)
    else
      _ -> nil
    end
  end

  defp maybe(node, known) do
    case {node["from"], first(node, known)} do
      {[%{"constant" => "null"}], _} -> :none
      {_, held} when held != nil and not is_tuple(held) -> :one
      _ -> nil
    end
  end

  defp first(node, known), do: node["from"] |> List.wrap() |> List.first() |> of(known)

  # What the function that a node gets returns, if it returns.
  defp function(node, _known, ctx), do: with(:failed <- code(node, ctx), do: nil)

  # The same, or that it fails. Its parameters are elements, and these are not `null`,
  # but for what it captured.
  defp code(%{"from" => [%{"node" => i} | _]}, ctx) do
    lambda = elem(ctx.nodes, i)

    case lambda["lambda"] == true and ctx.returned.(lambda) do
      false -> nil
      {:parameter, n} -> if n >= captured(lambda), do: :value
      held -> held
    end
  end

  defp code(_node, _ctx), do: nil

  defp captured(lambda),
    do: lambda["from"] |> List.wrap() |> Enum.count(&(&1 != %{"this" => true}))

  # A number that the code has as an argument.
  defp number(node, n) do
    text = Enum.at(node["arguments"] || [], n)
    if is_binary(text) and text =~ ~r/^-?\d{1,18}$/, do: text
  end
end
