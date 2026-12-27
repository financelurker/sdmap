# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Cleanups do
  @moduledoc """
  A control flow as a diagram draws it: code that a compiler copied to
  each way out of a protected range (`cleanups` of a `control_flow`, see
  the specification) is there once. All ways lead into it, and a decision
  behind it leads on, each way with its guard: `return` where the method
  returns next, `exception` where the flow came from an exception, `next`
  otherwise.

  The nodes keep their numbers. Those of the other copies stay without
  edges, as the specification has it for code that nothing reaches, and
  the decision and, where needed, a merge stand after the last node.
  """

  @doc "The control flow with each cleanup once."
  @spec once(map()) :: map()
  def once(%{"cleanups" => [_ | _] = cleanups} = flow) do
    # A cleanup within another one goes with its copy.
    cleanups
    |> Enum.sort_by(fn %{"copies" => copies} -> {-length(List.flatten(copies)), copies} end)
    |> Enum.reduce(flow, &join/2)
    |> Map.delete("cleanups")
  end

  def once(flow), do: flow

  defp join(%{"copies" => copies}, flow) do
    # A handler that protects code outside the copy leads into it.
    thrown =
      for r <- flow["regions"], c <- copies, r["handler"] in c, r["nodes"] -- c != [], do: c

    entered = for e <- flow["edges"], c <- copies, e["to"] in c, e["from"] not in c, do: c

    case Enum.filter(copies, &(&1 in entered and &1 not in thrown)) ++ Enum.uniq(thrown) do
      [shown | [_ | _] = others] -> join(shown, others, thrown, flow)
      _ -> flow
    end
  end

  defp join(shown, others, thrown, %{"nodes" => nodes, "edges" => edges} = flow) do
    copies = [shown | others]
    copied = Enum.concat(copies)
    raw = List.to_tuple(nodes)
    decision = tuple_size(raw)
    into = Enum.filter(edges, &(&1["to"] in copied and &1["from"] not in copied))

    {merge, entry} =
      if (length(into) > 1 or thrown != []) and elem(raw, hd(shown))["kind"] != "merge",
        do: {[%{"kind" => "merge"}], decision + 1},
        else: {[], hd(shown)}

    kept = Enum.flat_map(edges, &kept(&1, shown, copied, decision))
    ways = for c <- copies, do: ways(c, c in thrown, edges, raw, decision)

    new =
      Enum.map(into, &%{&1 | "to" => entry}) ++
        for(_ <- merge, do: %{"from" => entry, "to" => hd(shown)}) ++ Enum.concat(ways)

    %{
      flow
      | "nodes" => nodes ++ [%{"kind" => "decision", "condition" => ""} | merge],
        "edges" =>
          (kept ++ new) |> Enum.uniq() |> Enum.sort_by(&{&1["from"], &1["to"], &1["guard"] || ""}),
        "regions" =>
          failing(flow["regions"], shown, others, edges, raw) ++
            regions(flow["regions"], shown, Enum.concat(others))
    }
  end

  # An edge of the one that is shown, its ways out into the decision, or one
  # apart from all copies.
  defp kept(%{"from" => from, "to" => to} = edge, shown, copied, decision) do
    cond do
      from in shown and to not in shown -> [%{edge | "to" => decision}]
      from in shown or (from not in copied and to not in copied) -> [edge]
      true -> []
    end
  end

  defp ways(copy, thrown?, edges, raw, decision) do
    for %{"from" => from, "to" => to} <- edges, from in copy, to not in copy do
      %{"from" => decision, "to" => to, "guard" => way(thrown?, elem(raw, to))}
    end
  end

  defp way(true, _next), do: "exception"
  defp way(false, %{"kind" => "return"}), do: "return"
  defp way(false, _next), do: "next"

  # After an exception, a `close()` that fails does not replace it: the copy
  # there has a handler that the one that is shown has not, and goes on. The
  # shown one gets this way, before those out of the whole.
  defp failing(regions, shown, others, edges, raw) do
    steps = fn copy -> Enum.reject(copy, &(elem(raw, &1)["kind"] == "merge")) end
    to_shown = steps.(shown)

    for copy <- others,
        same = copy |> steps.() |> Enum.zip(to_shown),
        missing = Enum.drop(steps.(copy), length(to_shown)),
        %{"nodes" => [_ | _] = nodes, "handler" => h} = r <- regions,
        h in missing and nodes -- copy == [],
        nodes = for({i, at} <- same, i in nodes, do: at),
        nodes != [],
        [to] <- [for(e <- edges, e["from"] in copy, e["to"] not in copy, uniq: true, do: e["to"])] do
      %{r | "nodes" => nodes, "handler" => to}
    end
  end

  # The regions without the copies; a handler that is one leads to the one
  # that is shown.
  defp regions(regions, shown, gone) do
    for %{"nodes" => nodes, "handler" => h} = r <- regions, nodes -- gone != [] do
      into? = h in gone or (h in shown and nodes -- shown != [])
      %{r | "nodes" => nodes -- gone, "handler" => if(into?, do: hd(shown), else: h)}
    end
  end
end
