# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Unread do
  @moduledoc """
  The fields whose content no code can get at: what `SdmapJar.Lambdas`
  stores there never runs.

  Such a field is an instance field that is private or visible in its
  package only, without annotations, and no method of the source reads it
  but to add to it (`steps.add(task)`). If it holds a collection, each
  write must be a new one of the JDK that the method uses for nothing
  else, so that no other code has it.

  A private field may also hold futures that never have a result
  (`pending`): each write is a new one that the method uses for nothing
  else, and all that the class does with the field is to read the future or
  to add callbacks to it.

  In doubt a field counts as read: if a class of its package has a method
  whose control flow is cut or that looks up fields by reflection, or if a
  method reads a field of that name through another class.
  """

  alias SdmapJavaArchive.Later

  # Calls that put something in a collection, and give nothing of it back.
  @adders ~w(add addAll addFirst addLast offer push put putAll putIfAbsent set)

  # Calls that give access to fields by their names.
  @lookups ~w(java.lang.Class#getDeclaredField java.lang.invoke.MethodHandles$Lookup#findVarHandle
              java.lang.invoke.MethodHandles$Lookup#findStaticVarHandle)

  @typedoc """
  The fields, by class and name, that no code reads (`unread`), those of
  them whose collection no other code has (`own`), and those whose future
  no code gives a result (`pending`).
  """
  @type t :: %{
          unread: MapSet.t({String.t(), String.t()}),
          own: MapSet.t({String.t(), String.t()}),
          pending: MapSet.t({String.t(), String.t()})
        }

  @doc "Names of the methods that add to a collection."
  @spec adders() :: [String.t()]
  def adders, do: @adders

  @doc "These fields of the classes, in one pass over their methods."
  @spec read([map()]) :: t()
  def read(classes) do
    facts =
      for class <- classes,
          method <- class.methods,
          fact <- facts(class.name, method),
          into: MapSet.new(),
          do: fact

    declared = for class <- classes, f <- class.fields, do: {{class.name, f.name}, f}
    known = Map.new(declared)

    # Through a class that does not declare it, any field of that name.
    elsewhere =
      for {what, {_, name} = field} <- facts, not is_map_key(known, field), do: {what, name}

    facts = MapSet.union(facts, MapSet.new(elsewhere))

    none? = fn what, {_, name} = field ->
      {what, field} not in facts and {what, name} not in facts
    end

    unread =
      for {{class, _} = field, f} <- declared,
          hidden?(f),
          none?.(:read, field),
          {:cut, package(class)} not in facts,
          do: field

    pending =
      for {{class, _} = field, f} <- declared,
          hidden?(f) and "private" in f.access,
          {:future, field} in facts,
          none?.(:used, field),
          {:cut, package(class)} not in facts,
          do: field

    %{
      unread: MapSet.new(unread),
      own: unread |> Enum.filter(&none?.(:shared, &1)) |> MapSet.new(),
      pending: MapSet.new(pending)
    }
  end

  @doc "The classes of the fields that the nodes of a method use, by the name of the field."
  @spec classes([map()]) :: %{String.t() => [String.t()]}
  def classes(nodes) do
    used =
      for %{"kind" => kind, "field" => name, "class" => class} when kind in ["read", "write"] <-
            nodes,
          uniq: true,
          do: {name, class}

    Enum.group_by(used, &elem(&1, 0), &elem(&1, 1))
  end

  @doc "Whether each field of that name that a method uses (`classes/1`) is one of the `fields`."
  @spec all?(MapSet.t({String.t(), String.t()}), %{String.t() => [String.t()]}, String.t()) ::
          boolean()
  def all?(fields, classes, name) do
    classes = classes[name] || []
    classes != [] and Enum.all?(classes, &({&1, name} in fields))
  end

  defp hidden?(%{access: access, annotations: annotations}),
    do: annotations == [] and not Enum.any?(~w(public protected static), &(&1 in access))

  defp facts(_class, %{control_flow: nil}), do: []
  defp facts(class, %{control_flow: %{"truncated" => true}}), do: [{:cut, package(class)}]

  defp facts(class, %{control_flow: %{"nodes" => nodes}}) do
    if Enum.any?(nodes, &lookup?/1), do: [{:cut, package(class)}], else: facts(nodes)
  end

  defp facts(nodes) do
    reads = for %{"kind" => "read"} = n <- nodes, do: {n["class"], n["field"]}
    writes = for %{"kind" => "write"} = n <- nodes, do: n
    if reads == [] and writes == [], do: [], else: facts(nodes, reads, writes)
  end

  defp lookup?(%{"method" => key}) when is_binary(key), do: String.starts_with?(key, @lookups)
  defp lookup?(_node), do: false

  defp facts(nodes, reads, writes) do
    used = Enum.frequencies(for n <- nodes, i <- given(n), do: i)

    adds =
      for {%{"method" => "java.util." <> _ = key, "on" => %{"field" => name}}, i} <-
            Enum.with_index(nodes),
          adder?(key),
          not is_map_key(used, i),
          do: name

    adds = Enum.frequencies(adds)
    names = Enum.frequencies_by(reads, &elem(&1, 1))
    nodes = List.to_tuple(nodes)

    for({_, name} = field <- reads, names[name] > Map.get(adds, name, 0), do: {:read, field}) ++
      for(
        n <- writes,
        not fresh?(n["value"], nodes, used),
        do: {:shared, {n["class"], n["field"]}}
      ) ++ futures(nodes, names, reads, writes, used)
  end

  # The fields that get a future without a result (`:future`), and those
  # that the method uses for more than to read one or to add callbacks.
  defp futures(nodes, names, reads, writes, used) do
    {asked, given} =
      nodes
      |> Tuple.to_list()
      |> Enum.flat_map(&uses/1)
      |> Enum.split_with(&match?({:asked, _}, &1))

    asked = Enum.frequencies(asked)
    given = MapSet.new(given)

    for(
      {_, name} = field <- reads,
      asked[{:asked, name}] != names[name] or name in given,
      do: {:used, field}
    ) ++
      for n <- writes, field = {n["class"], n["field"]} do
        if future?(n["value"], nodes, used), do: {:future, field}, else: {:used, field}
      end
  end

  # The names of the fields that a node gets: `asked` those of futures that
  # it gives no result.
  defp uses(node) do
    {asked, on} =
      with %{"method" => "java.util.concurrent.Complet" <> _ = key, "on" => %{"field" => name}} <-
             node,
           true <- node["lambda"] != true and Later.resultless?(key) do
        {[{:asked, name}], nil}
      else
        _ -> {[], node["on"]}
      end

    asked ++ fields([on, node["from"], node["value"]])
  end

  defp fields(values) when is_list(values), do: Enum.flat_map(values, &fields/1)
  defp fields(%{"field" => name} = value), do: [name | fields(value["of"])]
  defp fields(%{"one_of" => values}), do: fields(values)
  defp fields(%{"computed" => values}), do: fields(values)
  defp fields(%{"of" => value}), do: fields(value)
  defp fields(_value), do: []

  defp future?(%{"node" => i}, nodes, used),
    do: nodes |> elem(i) |> Later.open?() and used[i] == 1

  defp future?(_value, _nodes, _used), do: false

  # A new collection of the JDK that nothing else in the method gets.
  defp fresh?(%{"node" => i}, nodes, used),
    do:
      match?(%{"kind" => "create", "class" => "java.util." <> _}, elem(nodes, i)) and used[i] == 1

  defp fresh?(_value, _nodes, _used), do: false

  # The nodes whose results a node gets.
  defp given(node), do: held([node["on"], node["from"], node["value"]])

  defp held(values) when is_list(values), do: Enum.flat_map(values, &held/1)
  defp held(%{"node" => i}), do: [i]
  defp held(%{"one_of" => values}), do: held(values)
  defp held(%{"computed" => values}), do: held(values)
  defp held(%{"of" => value}), do: held(value)
  defp held(_value), do: []

  defp adder?(key), do: key |> String.split(["#", "("]) |> Enum.at(1) |> Kernel.in(@adders)
  defp package(class), do: String.replace(class, ~r/[^.]*$/, "")
end
