# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Lambdas do
  @moduledoc """
  Which call gets each lambda and function reference of a control flow.

  A lambda or reference is a `call` node with `lambda: true` that stands
  where the code makes it. The data flow (the `from` of the other calls,
  see the specification) names the calls that get it, in any language.

  Outputs show a lambda at the call that gets it, not before it, or at the
  one that is made on it. Where the map says that it runs at a later call
  (`runs`), the steps that lead there move to that call (`at_runs/2`).
  """

  @doc """
  For each lambda node among the `nodes` of a control flow, the number of
  the call that gets it, if the data flow names exactly one.

      iex> SdmapUml.Lambdas.receivers([
      ...>   %{"kind" => "call", "method" => "A#-run/1-fun-0-/1", "lambda" => true},
      ...>   %{"kind" => "call", "method" => "Enum#map/2", "from" => [%{"parameter" => 0}, %{"node" => 0}]}
      ...> ])
      %{0 => 1}
  """
  @spec receivers([map()]) :: %{non_neg_integer() => non_neg_integer()}
  def receivers(nodes) do
    lambdas = for {%{"kind" => "call", "lambda" => true}, i} <- Enum.with_index(nodes), do: i

    if lambdas == [], do: %{}, else: receivers(MapSet.new(lambdas), nodes)
  end

  defp receivers(lambdas, nodes) do
    for {%{"kind" => "call", "from" => from} = n, j} <- Enum.with_index(nodes),
        n["lambda"] != true,
        i <- from |> Enum.flat_map(&given/1) |> Enum.uniq(),
        i < j and MapSet.member?(lambdas, i) do
      {i, j}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn
      {i, [j]} -> [{i, j}]
      _ -> []
    end)
    |> Map.new()
  end

  @doc """
  The calls made on lambdas of the control flow, by number, each with the
  lambdas that may be the one called: `r.run()` with `r = () -> a()`.

      iex> SdmapUml.Lambdas.calls([
      ...>   %{"kind" => "call", "method" => "A#l()", "lambda" => true},
      ...>   %{"kind" => "call", "method" => "A#l()", "on" => %{"node" => 0}}
      ...> ])
      %{1 => [0]}
  """
  @spec calls([map()]) :: %{non_neg_integer() => [non_neg_integer()]}
  def calls(nodes) do
    lambdas =
      for {%{"lambda" => true, "method" => key}, i} <- Enum.with_index(nodes), do: {i, key}

    for {%{"kind" => "call", "on" => on} = n, j} <- Enum.with_index(nodes),
        lambdas != [] and n["lambda"] != true,
        given = given(on),
        called =
          for({i, key} <- lambdas, i in given, key in [n["method"] | n["handed"] || []], do: i),
        called != [],
        into: %{},
        do: {j, called}
  end

  @doc """
  The control flow with each chain (one of `steps`) whose lambda runs at a
  later call (`runs`) right before the chain of that call: a stream that is
  built first and read later does its work where it is read.
  """
  @spec at_runs(map(), [map()]) :: map()
  def at_runs(%{"nodes" => nodes} = flow, steps) do
    chains = for %{"kind" => "chain", "nodes" => all} <- steps, do: all

    for {%{"lambda" => true, "runs" => at}, i} <- Enum.with_index(nodes),
        chain = Enum.find(chains, &(i in &1)),
        to = Enum.find(chains, [at], &(at in &1)),
        chain != to,
        uniq: true do
      {chain, to}
    end
    |> Enum.reduce(flow, fn {chain, to}, flow -> move(flow, chain, to) end)
  end

  # Moves the nodes `chain`, a straight way, before the first of `to`.
  defp move(%{"edges" => edges} = flow, chain, to) do
    with [%{"to" => first} = into] <- entering(edges, chain),
         [%{"to" => next} = out] <- leaving(edges, chain),
         [%{"to" => at}] when at != next <- entering(edges, to) do
      others = edges -- [into, out | entering(edges, to)]
      to_chain = for edge <- entering(edges, to) -- [into, out], do: %{edge | "to" => first}
      moved = [%{into | "to" => next}, %{out | "to" => at}]

      edges =
        Enum.sort_by(others ++ to_chain ++ moved, &{&1["from"], &1["to"], &1["guard"] || ""})

      %{flow | "edges" => edges, "regions" => regions(flow["regions"], chain, at)}
    else
      _ -> flow
    end
  end

  defp entering(edges, nodes),
    do: Enum.filter(edges, &(&1["from"] not in nodes and &1["to"] in nodes))

  defp leaving(edges, nodes),
    do: Enum.filter(edges, &(&1["from"] in nodes and &1["to"] not in nodes))

  defp regions(regions, chain, at) do
    for %{"nodes" => nodes} = region <- regions || [] do
      %{region | "nodes" => Enum.sort((nodes -- chain) ++ if(at in nodes, do: chain, else: []))}
    end
  end

  # The nodes a value may be the result of, alone or in a list.
  defp given(%{"node" => i}), do: [i]
  defp given(%{"one_of" => values}), do: Enum.flat_map(values, &given/1)
  defp given(%{"computed" => values}), do: Enum.flat_map(values, &given/1)
  defp given(_value), do: []
end
