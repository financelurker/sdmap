# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Passed do
  @moduledoc """
  What holds for a parameter of a method also holds for that of its callers
  that pass it on: `void later(Runnable r) { submit(r); }` starts `r` if
  `submit` starts what it gets.
  """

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
