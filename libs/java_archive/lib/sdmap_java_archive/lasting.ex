# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Lasting do
  @moduledoc """
  Whether an object still holds what a method gives it when the method goes on to use
  that object:

      tasks.add(task);
      tasks.remove(task);            // or clear(), or put() under the same key
      tasks.forEach(Runnable::run);  // does not run the task

  It asks for collections, maps, and all other objects of the JDK that take something back
  by `remove…` what they got by `add…`, such as a listener. The method must make the object
  itself. As soon as other code may have the object before it gets something, nothing is said.

  From each call that gives something the control flow is followed to the first use of the
  object that may run what it holds, over what takes it back. A graph has at most 5,000 nodes
  (see `SdmapJavaArchive.ControlFlow`), and only what is taken back somewhere is followed.
  """

  alias SdmapJavaArchive.Held

  # What puts one thing into a collection or a map.
  @adders ~w(add addFirst addLast offer offerFirst offerLast push put)
  # What neither runs nor hands on what is there, if the code does not use the result.
  @quiet @adders ++ ~w(clear contains containsKey containsValue isEmpty putIfAbsent remove size)
  @takes ~r/#(clear|remove\w*|put)\(/

  @typedoc """
  What a call gives an object is not there any more at any later use of it (`:gone`), or on
  some ways not (`:maybe`).
  """
  @type lasting :: :gone | :maybe

  @doc """
  The nodes of a control flow that give an object something which it does not hold on every
  way to where the method uses the object, and those that take it back.
  """
  @spec read(map() | nil) :: %{non_neg_integer() => lasting()}
  def read(%{"nodes" => nodes, "edges" => edges, "truncated" => false} = flow) do
    taken = for node <- nodes, takes?(node), into: MapSet.new(), do: node["on"]["node"]
    made = made(nodes, taken)

    if map_size(made) == 0 do
      %{}
    else
      handled = for r <- flow["regions"] || [], i <- r["nodes"], do: {i, r["handler"]}
      ways = Enum.map(edges, &{&1["from"], &1["to"]}) ++ handled

      ctx = %{
        next: Enum.group_by(ways, &elem(&1, 0), &elem(&1, 1)),
        used: used(nodes)
      }

      for {i, uses} <- made, found <- found(uses, i, ctx), into: %{}, do: found
    end
  end

  def read(_flow), do: %{}

  defp takes?(%{"on" => %{"node" => _}, "method" => "java" <> _ = key} = node),
    do: not is_map_key(node, "lambda") and key =~ @takes

  defp takes?(_node), do: false

  # The nodes that use each object of the JDK which the method makes and takes something from.
  defp made(nodes, taken) do
    made =
      for {%{"kind" => "create", "class" => "java" <> _}, i} <- Enum.with_index(nodes),
          i in taken,
          into: %{},
          do: {i, []}

    for {node, at} <- nodes |> Enum.with_index() |> Enum.reverse(),
        i <- places(node),
        is_map_key(made, i),
        reduce: made,
        do: (made -> Map.update!(made, i, &[{node, at} | &1]))
  end

  defp places(node), do: [node["on"], node["value"], node["from"]] |> Held.places() |> Enum.uniq()

  defp used(nodes), do: for(node <- nodes, i <- places(node), into: MapSet.new(), do: i)

  # The calls that give an object something, and those that take it back.
  defp found(uses, i, ctx) do
    on =
      for {%{"on" => %{"node" => ^i}, "method" => key} = n, at} <- uses,
          do: {Held.name(key), n, at}

    given = for {name, n, at} <- on, thing = gives(name, List.wrap(n["from"])), do: {at, thing}

    taking = for {name, n, at} <- on, thing <- takes(name, List.wrap(n["from"])), do: {thing, at}

    if given == [] or taking == [] do
      []
    else
      object = object(given, taking, uses, i, ctx)
      # A call that takes a value back gets it, but does not run it.
      back =
        for {{what, _} = thing, at} <- taking, what != :key, object.times[thing], do: {at, :gone}

      back ++ for {at, thing} <- given, how = lasting(at, thing, object, ctx.next), do: {at, how}
    end
  end

  defp object(given, taking, uses, i, ctx) do
    busy = for {n, k} <- uses, not quiet?(n, k, i, ctx), do: {n, k}
    others = for {n, k} <- busy, not at_once?(n), after_it <- ctx.next[k] || [], do: after_it
    taking = Enum.group_by(taking, &elem(&1, 0), &elem(&1, 1))

    %{
      taking: Map.new(taking, fn {thing, at} -> {thing, MapSet.new(at)} end),
      times: Enum.frequencies_by(given, &elem(&1, 1)),
      busy: MapSet.new(busy, &elem(&1, 1)),
      # Where other code may have the object, or a view of it, already.
      seen: walk(others, %{}, ctx.next, fn _ -> false end)
    }
  end

  # What a call gives: the value, with the name of what takes it, or for a map the key.
  defp gives("put", [key, %{"node" => _}]), do: known_key(key)
  defp gives(name, [_ | _] = from) when name in @adders, do: value("", List.last(from))
  defp gives("addAll", _from), do: nil
  defp gives("add" <> what, [_ | _] = from), do: value(what, List.last(from))
  defp gives(_name, _from), do: nil

  defp value(what, %{"node" => _} = value), do: {what, value}
  defp value(_what, _value), do: nil

  # A constant that the control flow has in full.
  defp known_key(%{"constant" => text} = key),
    do: if(String.contains?(text, "…"), do: nil, else: {:key, key})

  defp known_key(%{"static" => _} = key), do: {:key, key}
  defp known_key(_key), do: nil

  # What a call takes back, also by putting something else there.
  defp takes("clear", []), do: [:all]
  defp takes("put", [key, _value]), do: List.wrap(known_key(key))

  defp takes(name, [first | _] = from) when name in ~w(remove removeFirstOccurrence),
    do:
      List.wrap(known_key(first)) ++
        if(match?([_], from), do: List.wrap(value("", first)), else: [])

  defp takes("remove" <> what, from),
    do: for(value <- from, thing = value(what, value), do: thing)

  defp takes(_name, _from), do: []

  defp lasting(at, thing, object, next) do
    takes = for key <- [thing, :all], found = object.taking[key], do: found

    if takes != [] and not is_map_key(object.seen, at) do
      takes? = fn i -> i != at and Enum.any?(takes, &(i in &1)) end
      {how, again?} = follow(at, object.busy, takes?, next)
      if not (left?(thing, object) and (again? or object.times[thing] > 1)), do: how
    end
  end

  # Whether one is left of what an object got twice: not under a key, nor once it is cleared.
  defp left?({:key, _}, _object), do: false
  defp left?(thing, object), do: is_map_key(object.taking, thing)

  # From node `at` on: whether a use comes before anything takes the thing back, and after.
  defp follow(at, busy, takes?, next) do
    use? = &(&1 == at or &1 in busy)
    seen = walk(next[at] || [], %{}, next, &(use?.(&1) or takes?.(&1)))
    back = for {i, _} <- seen, takes?.(i), after_it <- next[i] || [], do: after_it

    how =
      cond do
        not Enum.any?(seen, &(elem(&1, 0) in busy)) -> :gone
        Enum.any?(walk(back, %{}, next, use?), &(elem(&1, 0) in busy)) -> :maybe
        true -> nil
      end

    {how, is_map_key(seen, at)}
  end

  defp quiet?(%{"on" => %{"node" => i}, "method" => key} = node, at, i, ctx)
       when is_binary(key) do
    name = Held.name(key)

    i not in Held.places(List.wrap(node["from"])) and at not in ctx.used and
      (name in @quiet or name =~ ~r/^(add|remove)[A-Z]/)
  end

  defp quiet?(_node, _at, _i, _ctx), do: false

  # A call on the object that gives back no other object and hands it to nothing.
  defp at_once?(%{"method" => key, "on" => _} = node) when is_binary(key),
    do: key =~ ~r/\)[VZIJFDSBC]$/ and Held.places(List.wrap(node["from"])) == []

  defp at_once?(_node), do: false

  # The nodes from `open` on, each up to the first that `stop?` accepts.
  defp walk([], seen, _next, _stop?), do: seen

  defp walk([i | open], seen, next, stop?) do
    cond do
      is_map_key(seen, i) -> walk(open, seen, next, stop?)
      stop?.(i) -> walk(open, Map.put(seen, i, true), next, stop?)
      true -> walk((next[i] || []) ++ open, Map.put(seen, i, true), next, stop?)
    end
  end
end
