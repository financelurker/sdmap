# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Passed do
  @moduledoc """
  What holds for a parameter of a method also holds for that of its callers
  that pass it on: `void later(Runnable r) { submit(r); }` starts `r` if
  `submit` starts what it gets.
  """

  alias SdmapJavaArchive.Hierarchy

  # A call through a type with more implementations than this leads to none of them.
  @max_implementations 4

  @typedoc """
  How parameters lead to some at the `ends`: which ones do, which one each is passed to,
  and the methods that a call of one runs.
  """
  @type way :: %{
          ends: MapSet.t(parameter()),
          leading: MapSet.t(parameter()),
          down: [{parameter(), parameter()}],
          called: (String.t() -> [String.t()])
        }

  @typedoc "A parameter: the key of its method and its number."
  @type parameter :: {String.t(), non_neg_integer()}

  @doc """
  The parameters in `found`, or pairs of one and a fact about it, with those
  that methods pass to one of them, over any number of methods, as `passing/1`
  tells of one or several sets of classes. It grows with the calls that pass a
  parameter, for each different fact.
  """
  @spec on([parameter() | {parameter(), term()}], [{parameter(), parameter()}]) :: MapSet.t()
  def on(found, passing) do
    passing = Enum.group_by(passing, &elem(&1, 0), &elem(&1, 1))
    found |> follow(passing, %{}) |> Map.keys() |> MapSet.new()
  end

  @doc """
  The keys of the methods that a call of the method with a key may run: the one that a
  super class has, or what implements or overrides it (see
  `SdmapJavaArchive.Hierarchy.overrides/1`), if these are few.
  """
  @spec called(Hierarchy.t(), [Hierarchy.overriding()]) :: (String.t() -> [String.t()])
  def called(hierarchy, overriding) do
    below =
      overriding
      |> Enum.group_by(&key(elem(&1, 1)), &key(elem(&1, 0)))
      |> Map.reject(fn {_key, all} -> length(all) > @max_implementations end)

    fn key ->
      key = resolved(key, hierarchy)
      [key | Map.get(below, key, [])]
    end
  end

  defp resolved(key, hierarchy) do
    [class, rest] = String.split(key, "#", parts: 2)
    [name, args] = String.split(rest, "(", parts: 2)

    case Hierarchy.resolve(hierarchy, {class, name, "(" <> args}) do
      {:ok, target} -> key(target)
      _ -> key
    end
  end

  defp key({class, name, descriptor}), do: "#{class}##{name}#{descriptor}"

  @doc "The way of parameters to `ends` through `passing/1`, over calls that `called/2` resolves."
  @spec way(
          [{parameter(), parameter()}],
          (String.t() -> [String.t()]),
          [parameter()]
        ) :: way()
  def way(passing, called, ends) do
    passing = for {{key, at}, from} <- passing, to <- called.(key), do: {{to, at}, from}
    leading = on(ends, passing)
    down = for {to, from} <- passing, to in leading, do: {from, to}
    %{ends: MapSet.new(ends), leading: leading, down: down, called: called}
  end

  @doc "Whether what a call passes for a parameter leads to one of the ends."
  @spec leads?(way(), parameter()) :: boolean()
  def leads?(way, parameter), do: reached(way, parameter) != []

  defp reached(way, {key, at}),
    do: for(to <- way.called.(key), {to, at} in way.leading, do: {to, at})

  @doc """
  The facts about parameters in `found` that methods hand down to one of the ends, each
  with that one: `bus.add(task)` where `add(Runnable r) { tasks.add(r); }`.
  """
  @spec arriving([{parameter(), term()}], way()) :: [{parameter(), term()}]
  def arriving(found, way) do
    arrived = for {parameter, fact} <- found, to <- reached(way, parameter), do: {to, fact}
    for {at, _fact} = one <- on(arrived, way.down), at in way.ends, do: one
  end

  @doc "Each parameter that a call gets with the one of its caller that it passes on."
  @spec passing([map()]) :: [{parameter(), parameter()}]
  def passing(classes) do
    for class <- classes,
        %{control_flow: %{"nodes" => nodes}} = method <- class.methods,
        %{"method" => key, "from" => from} = node when is_list(from) <- nodes,
        is_binary(key) and not is_map_key(node, "lambda"),
        {%{"parameter" => n}, at} <- Enum.with_index(from),
        do: {{key, at}, {"#{class.name}##{method.name}#{method.descriptor}", n}}
  end

  defp follow([], _passing, seen), do: seen

  defp follow([one | rest], passing, seen) do
    if is_map_key(seen, one),
      do: follow(rest, passing, seen),
      else:
        one
        |> above(passing)
        |> Enum.reduce(rest, &[&1 | &2])
        |> follow(passing, Map.put(seen, one, true))
  end

  defp above({{_key, _at} = parameter, fact}, passing),
    do: for(from <- Map.get(passing, parameter, []), do: {from, fact})

  defp above(parameter, passing), do: Map.get(passing, parameter, [])
end
