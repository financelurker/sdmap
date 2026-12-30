# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Unchanged do
  @moduledoc """
  Whether an object is, at a node of a method's `control_flow`, the one that
  the method got, and stays so: no other node that may run before or after
  it may change the object.

  Any call, creation or write that gets the object may change it: directly
  (`e.setStatus(…)`), through a variable of its own, or as it keeps the
  object in a field or a collection, which code may change later. What only
  looks at it does not: `Objects.requireNonNull(e)` and the like, a getter
  of the application (`getters/1`), and the nodes that the caller names.

  It takes one walk over the control flow for each parameter that something
  may change, however many nodes are asked about. The result of a node counts
  as changed wherever that happens, without a walk.
  """

  alias SdmapJavaFlow.Classes
  alias SdmapSdk.Element

  @max_same 5
  @looks for(
           {class, names} <- [
             {"Objects", ~w(requireNonNull isNull nonNull equals hash hashCode toString)},
             {"Optional", ~w(isPresent isEmpty)}
           ],
           name <- names,
           do: "java.util.#{class}##{name}"
         )
  @quiet ~w(initial read decision merge return throw final)

  @typedoc "A value of a control flow, such as `%{\"parameter\" => 0}`."
  @type value :: %{String.t() => term()}

  @typedoc """
  The `nodes` of a method, and for each value that a node may change, the
  nodes that run before or after such a node, or `:all`.
  """
  @type t :: %{nodes: tuple(), changed: %{value() => MapSet.t(non_neg_integer()) | :all}}

  @doc """
  The getters of the application, as class name, `#` and name: methods
  without parameters that only read fields, in the class and in each one
  that has or overrides them below it. One that returns an object of the
  application is none, as the caller may change that; an enum is a value. `classes`
  may have several with one name: a getter is one in all of them.
  """
  @spec getters(Classes.t(), [Element.t()]) :: MapSet.t(String.t())
  def getters(java, classes) do
    found =
      for class <- classes,
          [_ | _] = methods <- [without_parameters(java, class)],
          %{key: type} <- Classes.hierarchy(java, class),
          {name, reads?} <- methods,
          do: {type <> "#" <> name, reads?}

    {reads, others} = Enum.split_with(found, &elem(&1, 1))
    MapSet.difference(MapSet.new(reads, &elem(&1, 0)), MapSet.new(others, &elem(&1, 0)))
  end

  defp without_parameters(java, class) do
    for m <- Classes.methods(java, class),
        String.contains?(m.key, "()"),
        access = m.attributes["access"] || [],
        "bridge" not in access and "abstract" not in access,
        do: {Classes.method_name(m), reads?(java, m)}
  end

  defp reads?(java, method) do
    nodes = get_in(method.attributes, ["control_flow", "nodes"])
    [_, result] = String.split(method.key, "()", parts: 2)

    nodes != nil and Enum.all?(nodes, &(&1["kind"] in @quiet)) and
      case java.types[result |> String.trim_leading("L") |> String.trim_trailing(";") |> dots()] do
        nil -> not String.starts_with?(result, "[")
        type -> type.attributes["kind"] == "enum"
      end
  end

  defp dots(name), do: String.replace(name, "/", ".")

  @doc """
  What the nodes of a method may change. `getters` are those of
  `getters/1`, and `except` the numbers of nodes that change no object,
  such as those that save it.
  """
  @spec index(Element.t(), MapSet.t(String.t()), [non_neg_integer()]) :: t()
  def index(method, getters, except \\ []) do
    flow = method.attributes["control_flow"] || %{}
    nodes = List.to_tuple(flow["nodes"] || [])
    except = MapSet.new(except)

    users =
      for(
        {node, i} <- Enum.with_index(flow["nodes"] || []),
        node["kind"] in ["call", "create", "write"],
        i not in except,
        not looks?(node, getters),
        value <- got(node, nodes),
        do: {value, i}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    edges = if users == %{}, do: [], else: flow["edges"] || []
    next = Enum.group_by(edges, & &1["from"], & &1["to"])
    back = Enum.group_by(edges, & &1["to"], & &1["from"])

    changed =
      Map.new(users, fn
        {%{"node" => _} = value, _at} -> {value, :all}
        {value, at} -> {value, MapSet.union(beyond(at, next), beyond(at, back))}
      end)

    %{nodes: nodes, changed: changed}
  end

  # What a call gives on as it is counts where that is used.
  defp looks?(%{"same_as" => _}, _getters), do: true

  defp looks?(%{"kind" => "call", "method" => method} = node, getters) do
    [name, rest] = String.split(method, "(", parts: 2)

    name in @looks or
      (String.starts_with?(rest, ")") and node["lambda"] != true and name in getters)
  end

  defp looks?(_node, _getters), do: false

  # The parameters and results of nodes that a node gets, also what it reads
  # out of them and what a collection holds.
  defp got(node, nodes) do
    [node["on"], node["of"], node["value"], node["objects"], node["from"]]
    |> Enum.flat_map(&List.wrap/1)
    |> Enum.flat_map(&within(&1, nodes))
    |> Enum.uniq()
  end

  defp within(value, nodes) do
    case origin(value, nodes) do
      %{"parameter" => _} = value -> [value]
      %{"node" => i} = value -> [value | elem(nodes, i)["objects"] || []]
      %{"of" => %{} = of} -> within(of, nodes)
      _ -> []
    end
  end

  # The nodes that run after one of `nodes`, or before with the edges back.
  defp beyond(nodes, next), do: walk(nodes, next, MapSet.new())

  defp walk([], _next, seen), do: seen

  defp walk([i | rest], next, seen) do
    {rest, seen} =
      Enum.reduce(Map.get(next, i, []), {rest, seen}, fn j, {rest, seen} ->
        if j in seen, do: {rest, seen}, else: {[j | rest], MapSet.put(seen, j)}
      end)

    walk(rest, next, seen)
  end

  @doc """
  The value that nodes give on as it is, such as `orElseThrow()` of an
  `Optional`.
  """
  @spec origin(value() | nil, tuple()) :: value() | nil
  def origin(value, nodes), do: origin(value, nodes, @max_same)

  defp origin(%{"node" => i} = value, nodes, left) when left > 0 do
    case elem(nodes, i) do
      %{"same_as" => %{} = same} -> origin(same, nodes, left - 1)
      _ -> value
    end
  end

  defp origin(value, _nodes, _left), do: value

  @doc """
  Whether nothing before or after the node `at` may change the object that
  the value stands for: a parameter, or the result of a node, which counts as
  changed if any node may do so.
  """
  @spec at?(t(), value(), non_neg_integer()) :: boolean()
  def at?(%{changed: changed}, value, at) do
    case changed do
      %{^value => :all} -> false
      %{^value => nodes} -> at not in nodes
      _ -> true
    end
  end
end
