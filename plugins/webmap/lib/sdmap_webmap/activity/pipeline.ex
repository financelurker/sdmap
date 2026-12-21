# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.Pipeline do
  @moduledoc """
  Pipelines in a method's control flow: a Java stream, or a Reactor
  `Mono` or `Flux`, written as a chain of operator calls with lambdas and
  method references as their arguments.

  In the bytecode, such a chain is a run of calls without a branch: the
  source (`list.stream()`), then for each operator the code of its
  arguments (a lambda or method reference is created where it is passed,
  see `SdmapJavaArchive.ControlFlow`), then the operator's call. `chains/3`
  finds the runs and cuts them into steps: each operator with the nodes
  of its arguments.

  Everything here is read from the code: the operators' names and
  owners, the lambdas, method references and calls passed to them, and
  the types in their descriptors. Words that explain an operator in
  plain terms (`keep if` for `filter`) come from one fixed table
  (`label/3`), never from the code: what the table does not know keeps
  the operator's own name.

  A prototype: it knows the operators of `java.util.stream` and of
  Reactor's `Mono` and `Flux` by name.
  """

  @streams ~w(java.util.stream.Stream java.util.stream.IntStream java.util.stream.LongStream java.util.stream.DoubleStream)
  @reactive %{"reactor.core.publisher.Mono" => :mono, "reactor.core.publisher.Flux" => :flux}

  # Static methods of the pipeline types that make a new pipeline: they
  # are arguments (`Mono.error(…)`) or sources (`Stream.of(…)`), no steps.
  @factories ~w(of just error empty fromIterable fromArray fromStream fromCallable defer zip concat merge range iterate generate never when justOrEmpty create)

  @error_ops ~w(onErrorResume onErrorReturn onErrorMap)

  # Methods of collections that run a lambda for each element: a pipeline
  # of one step (`list.forEach(…)`, `list.removeIf(…)`, `map.forEach(…)`).
  @collections ~w(java.lang.Iterable java.util.Collection java.util.List java.util.ArrayList java.util.LinkedList java.util.Set java.util.HashSet java.util.TreeSet java.util.LinkedHashSet java.util.Map java.util.HashMap java.util.TreeMap java.util.LinkedHashMap)
  @each_ops ~w(forEach removeIf)

  # The collectors of `collect`, in the order they are checked.
  @collectors [
    {~w(toList toUnmodifiableList), "collect into a list"},
    {~w(toSet toUnmodifiableSet), "collect into a set"},
    {~w(toMap), "collect into a map"},
    {~w(groupingBy), "group by"},
    {~w(joining), "join into one text"},
    {~w(counting), "count"}
  ]

  @typedoc "A family of pipelines: how its elements come."
  @type family :: :stream | :mono | :flux

  @typedoc """
  A pipeline: the indices of all its nodes in the flow, in order, the
  source call if the run starts with one, and its steps: each operator
  call with the nodes of its arguments.
  """
  @type chain :: %{
          members: [non_neg_integer()],
          source: non_neg_integer() | nil,
          steps: [{non_neg_integer(), [non_neg_integer()]}],
          family: family()
        }

  @doc """
  The pipelines in a flow: `raw` its nodes as a tuple, `edges` its
  edges, `keep?` whether a node may stand inside a pipeline as an
  argument (a call of another bean, for example, ends a run). A run is a
  path of nodes, each with one successor that has no other predecessor.
  """
  @spec chains(tuple(), [map()], (non_neg_integer() -> boolean())) :: [chain()]
  def chains(raw, edges, keep?) do
    succ = Enum.group_by(edges, & &1["from"], & &1["to"])
    pred = Enum.group_by(edges, & &1["to"], & &1["from"])
    n = tuple_size(raw)

    {chains, _seen} =
      Enum.reduce(0..(n - 1)//1, {[], MapSet.new()}, fn i, {acc, seen} ->
        if MapSet.member?(seen, i) or not member?(elem(raw, i), i, keep?) or
             continues?(i, succ, pred, raw, keep?),
           do: {acc, seen},
           else: take_run(i, raw, succ, pred, keep?, acc, seen)
      end)

    Enum.reverse(chains)
  end

  defp take_run(i, raw, succ, pred, keep?, acc, seen) do
    run = walk(i, raw, succ, pred, keep?, [i])
    seen = Enum.reduce(run, seen, &MapSet.put(&2, &1))

    case cut(run, raw) do
      nil -> {acc, seen}
      chain -> {[chain | acc], seen}
    end
  end

  # Whether node `i` continues a run that starts before it.
  defp continues?(i, succ, pred, raw, keep?) do
    case Enum.uniq(Map.get(pred, i, [])) do
      [p] ->
        member?(elem(raw, p), p, keep?) and not each?(elem(raw, p)) and
          Enum.uniq(Map.get(succ, p, [])) == [i]

      _ ->
        false
    end
  end

  # A collection's `forEach` gives no pipeline to go on with.
  defp walk(i, raw, succ, pred, keep?, acc) do
    case if(each?(elem(raw, i)), do: [], else: Enum.uniq(Map.get(succ, i, []))) do
      [j] ->
        if Enum.uniq(Map.get(pred, j, [])) == [i] and member?(elem(raw, j), j, keep?) and
             j not in acc,
           do: walk(j, raw, succ, pred, keep?, [j | acc]),
           else: Enum.reverse(acc)

      _ ->
        Enum.reverse(acc)
    end
  end

  defp member?(%{"kind" => kind} = node, i, keep?) when kind in ["call", "create"],
    do: op?(node) or source?(node) or keep?.(i)

  # The object of a method reference (`prices::reprice`): javac reads it
  # and checks it for null right before.
  defp member?(%{"kind" => "read"}, i, keep?), do: keep?.({:receiver, i})

  defp member?(_node, _i, _keep?), do: false

  # A run becomes a pipeline from its source (or start) to its last
  # operator; arguments after it stay outside.
  defp cut(run, raw), do: cut(run, raw, Enum.filter(run, &op?(elem(raw, &1))))

  defp cut(_run, _raw, []), do: nil

  defp cut(run, raw, ops) do
    last = List.last(ops)
    start = Enum.find(run, &(op?(elem(raw, &1)) or source?(elem(raw, &1))))
    # Arguments before the first operator belong to it, unless a source
    # starts the pipeline. A collection's `forEach` takes only its lambda.
    first =
      cond do
        source?(elem(raw, start)) -> start
        each?(elem(raw, start)) -> lambda_start(run, start, raw)
        true -> hd(run)
      end

    members = run |> Enum.drop_while(&(&1 != first)) |> Enum.take_while(&(&1 != last))
    members = members ++ [last]
    source = if source?(elem(raw, first)), do: first
    body = if source, do: tl(members), else: members

    %{
      members: members,
      source: source,
      steps: steps(body, raw),
      family: family(owner(elem(raw, hd(ops))))
    }
  end

  # The first of the lambda and its bound object right before `op`.
  defp lambda_start(run, op, raw) do
    run
    |> Enum.take_while(&(&1 != op))
    |> Enum.reverse()
    |> Enum.take_while(&lambda_part?(elem(raw, &1)))
    |> List.last(op)
  end

  defp lambda_part?(%{"kind" => "read"}), do: true
  defp lambda_part?(%{"lambda" => true}), do: true
  defp lambda_part?(%{"method" => "java.util.Objects#requireNonNull(" <> _}), do: true
  defp lambda_part?(_node), do: false

  # Each operator with the arguments pushed before it.
  defp steps(body, raw) do
    {steps, []} =
      Enum.reduce(body, {[], []}, fn i, {steps, args} ->
        if op?(elem(raw, i)),
          do: {[{i, Enum.reverse(args)} | steps], []},
          else: {steps, [i | args]}
      end)

    Enum.reverse(steps)
  end

  @doc "Whether a node is a call of an operator of a pipeline type."
  @spec op?(map()) :: boolean()
  def op?(%{"kind" => "call", "method" => key} = node) when is_binary(key) do
    node["lambda"] != true and
      ((pipeline_type?(owner(node)) and name(key) not in @factories) or each?(node))
  end

  def op?(_node), do: false

  # `list.stream()`, `set.parallelStream()`, `Stream.of(…)`, `Flux.just(…)`.
  defp source?(%{"kind" => "call", "method" => key} = node) when is_binary(key) do
    node["lambda"] != true and
      ((name(key) in ["stream", "parallelStream"] and
          String.ends_with?(key, ")Ljava/util/stream/Stream;")) or
         (pipeline_type?(owner(node)) and name(key) in @factories and
            name(key) not in ["error", "empty", "never"]))
  end

  defp source?(_node), do: false

  defp pipeline_type?(class), do: class in @streams or Map.has_key?(@reactive, class)

  defp each?(%{"kind" => "call", "method" => key} = node) when is_binary(key),
    do:
      owner(node) in @collections and name(key) in @each_ops and
        String.contains?(key, "function/")

  defp each?(_node), do: false

  @doc "The family of a pipeline type."
  @spec family(String.t()) :: family()
  def family(class), do: Map.get(@reactive, class, :stream)

  @doc "The class part of a node's method key."
  @spec owner(map()) :: String.t()
  def owner(%{"method" => key}) when is_binary(key), do: key |> String.split("#") |> hd()
  def owner(_node), do: ""

  @doc "The method name of a key `class#name(descriptor)`."
  @spec name(String.t()) :: String.t()
  def name(key) do
    case String.split(key, "#", parts: 2) do
      [_c, m] -> m |> String.split("(", parts: 2) |> hd()
      _ -> ""
    end
  end

  @doc """
  The parameter types and the result type of a method key's descriptor,
  as class names (`nil` for `void`).
  """
  @spec types(String.t()) :: {[String.t()], String.t() | nil}
  def types(key) do
    with [_, rest] <- String.split(key, "(", parts: 2),
         [params, ret] <- String.split(rest, ")", parts: 2) do
      {parse(params, []), ret |> parse([]) |> List.first()}
    else
      _ -> {[], nil}
    end
  end

  defp parse("", acc), do: Enum.reverse(acc)
  defp parse("V" <> rest, acc), do: parse(rest, acc)

  defp parse("[" <> rest, acc) do
    [elem, more] = parse_one(rest)
    parse(more, [elem <> "[]" | acc])
  end

  defp parse(s, acc) do
    [t, rest] = parse_one(s)
    parse(rest, [t | acc])
  end

  defp parse_one("L" <> rest) do
    case String.split(rest, ";", parts: 2) do
      [name, more] -> [String.replace(name, "/", "."), more]
      [name] -> [String.replace(name, "/", "."), ""]
    end
  end

  defp parse_one("[" <> rest) do
    [t, more] = parse_one(rest)
    [t <> "[]", more]
  end

  defp parse_one(""), do: ["?", ""]

  defp parse_one(<<c, rest::binary>>) do
    t =
      %{
        ?Z => "boolean",
        ?B => "byte",
        ?C => "char",
        ?S => "short",
        ?I => "int",
        ?J => "long",
        ?F => "float",
        ?D => "double",
        ?V => "void"
      }[c] || "?"

    [t, rest]
  end

  # ---- The table: operators in plain words ----

  @doc """
  The label of a step with the constants it is given (the `arguments` of
  its call in the control flow: one entry per parameter, `nil` for any
  other value) put into the fixed words where the table has a place for
  them: `buffer(100)` is "group into batches of 100", `flatMap(…, 4)` of a
  Flux "call and wait, up to 4 at once", `onErrorResume(X.class, …)` "on
  X, instead". Returns the label and the constants that found no place.
  """
  @spec with_constants(String.t() | nil, String.t(), family(), [String.t() | nil]) ::
          {String.t() | nil, [String.t()]}
  def with_constants(label, op, family, arguments) do
    case {op, family, Enum.reject(arguments, &is_nil/1)} do
      {_, _, []} -> {label, []}
      {"flatMap", :flux, [n]} -> {"call and wait, up to " <> n <> " at once", []}
      {"buffer", _, [n]} -> {"group into batches of " <> n, []}
      {op, _, [n]} when op in ["limit", "take"] -> {"take the first " <> n, []}
      {"skip", _, [n]} -> {"skip the first " <> n, []}
      {op, _, [c]} when op in @error_ops -> error_label(op, c)
      {_, _, rest} -> {label, rest}
    end
  end

  defp error_label(op, constant) do
    case String.split(constant, ".class") do
      [class, ""] -> {"on " <> class <> ", " <> error_tail(op), []}
      _ -> {Map.get(table(), op), [constant]}
    end
  end

  defp error_tail("onErrorResume"), do: "instead"
  defp error_tail("onErrorReturn"), do: "return"
  defp error_tail("onErrorMap"), do: "turn into"

  @doc """
  What a step does, in plain words, by the operator's name, its family
  and the names of the calls among its arguments (for `collect`, the
  collector): the fixed words of the table, or `nil` if the table does
  not know the operator.
  """
  @spec label(String.t(), family(), [String.t()]) :: String.t() | nil
  def label(op, family, arg_names)

  def label("collect", :stream, args) do
    Enum.find_value(@collectors, "collect", fn {names, text} ->
      if Enum.any?(names, &(&1 in args)), do: text
    end)
  end

  def label("flatMap", :stream, _args), do: "expand each into many with"
  def label("flatMap", :mono, _args), do: "call and wait"
  def label("flatMap", :flux, _args), do: "call and wait, several at once"
  def label("concatMap", _family, _args), do: "call and wait, one after another"
  def label("flatMapMany", _family, _args), do: "call and wait for many"
  def label("sorted", _family, []), do: "sort"
  def label(op, _family, _args), do: Map.get(table(), op)

  defp table do
    %{
      "filter" => "keep if",
      "map" => "transform with",
      "mapToObj" => "transform with",
      "mapToInt" => "transform with",
      "mapToLong" => "transform with",
      "mapToDouble" => "transform with",
      "sorted" => "sort by",
      "distinct" => "drop duplicates",
      "limit" => "take the first",
      "skip" => "skip the first",
      "peek" => "also, for each",
      "forEach" => "for each, do",
      "removeIf" => "remove if",
      "toList" => "collect into a list",
      "count" => "count",
      "findFirst" => "take the first",
      "findAny" => "take any",
      "anyMatch" => "check if any",
      "allMatch" => "check if all",
      "noneMatch" => "check if none",
      "reduce" => "combine with",
      "min" => "take the smallest by",
      "max" => "take the largest by",
      "switchIfEmpty" => "if none, use instead",
      "defaultIfEmpty" => "if none, use",
      "onErrorResume" => "on error, instead",
      "onErrorReturn" => "on error, return",
      "onErrorMap" => "on error, turn into",
      "doOnNext" => "also, for each",
      "doOnError" => "also, on error",
      "doOnSuccess" => "also, when done",
      "buffer" => "group into batches",
      "collectList" => "collect into a list",
      "then" => "when all are done",
      "thenReturn" => "when done, return",
      "zipWith" => "combine with",
      "timeout" => "give up after a time",
      "retry" => "retry",
      "take" => "take the first",
      "subscribe" => "start",
      "block" => "start and wait"
    }
  end

  @doc "Whether an operator keeps the type of the elements."
  @spec keeps_type?(String.t()) :: boolean()
  def keeps_type?(op),
    do:
      op in ~w(filter sorted distinct limit skip peek switchIfEmpty defaultIfEmpty onErrorResume onErrorReturn onErrorMap doOnNext doOnError doOnSuccess timeout retry take)

  @doc "Whether an operator maps each element by its function argument."
  @spec maps?(String.t()) :: boolean()
  def maps?(op), do: op in ~w(map mapToObj flatMap concatMap flatMapMany)

  @doc "Whether a failing step: one that turns a pipeline into an error or handles one."
  @spec error_step?(String.t()) :: boolean()
  def error_step?(op), do: op in ~w(onErrorResume onErrorReturn onErrorMap doOnError)
end
