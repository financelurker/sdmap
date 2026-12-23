# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Creation.Roles do
  @moduledoc """
  What a node of a Java method's control flow does to an object (see
  `t:SdmapJavaArchive.Creation.role/0`), from the attributes of the
  methods it calls: a fluent or plain setter, one that adds an element,
  the call that builds, a `with` copy, a routine that sets attributes of
  an object it is given, or a creation whose constructor stores its
  arguments.

  Only `build` is known by its name; the code of the called method proves
  every other role.
  """

  alias SdmapJavaArchive.Creation

  @typedoc """
  The attributes of the method with a key (`<class>#<name><descriptor>`),
  as the `jar` analyzer writes them, or `nil` for a method that the map
  does not hold.
  """
  @type lookup :: (String.t() -> map() | nil)

  @typedoc """
  The role that a technology above Java gives a method by its key, or
  `nil`.
  """
  @type more :: (String.t() -> Creation.role())

  @doc """
  The role of a node. `more` names the roles of methods that Java itself
  gives none.
  """
  @spec role(map(), lookup(), more()) :: Creation.role()
  def role(node, lookup, more \\ fn _key -> nil end)

  def role(%{"kind" => "create", "method" => key, "from" => [_ | _] = from}, lookup, _more)
      when is_binary(key) do
    case stored(key, length(from), lookup) do
      nil -> nil
      names -> {:fields, names}
    end
  end

  def role(%{"kind" => "call", "method" => key} = node, lookup, more) when is_binary(key) do
    env = %{lookup: lookup, more: more}

    case method_role(key, env) do
      nil -> routine_role(node, key, env)
      role -> role
    end
  end

  def role(_node, _lookup, _more), do: nil

  # The fields a constructor stores its `count` arguments in, by position,
  # if it stores each one in one field of its own.
  defp stored(key, count, lookup) do
    stores = (lookup.(key) || %{})["stores"] || []

    names =
      for k <- 0..(count - 1)//1, do: for(%{"parameter" => ^k, "name" => n} <- stores, do: n)

    if Enum.all?(names, &match?([n] when is_binary(n), &1)) and
         not Enum.any?(names, &String.contains?(hd(&1), "$")),
       do: Enum.map(names, &hd/1)
  end

  # A call's role by the called method alone.
  defp method_role(key, env) do
    attributes = env.lookup.(key) || %{}

    case {attributes["fluent"], attributes["property"]} do
      {%{"name" => name, "adds" => true}, _} -> {:add, name}
      {%{"name" => name}, _} -> {:set, name}
      {_, %{"access" => "write", "name" => name}} -> {:set, name}
      _ -> if name(key) == "build", do: :build, else: env.more.(key)
    end
  end

  defp name(key),
    do: key |> String.split("#") |> List.last() |> String.split("(", parts: 2) |> hd()

  # A role that the called method's own control flow proves: a copy with
  # one attribute changed, or a routine that sets attributes of an object
  # it is given.
  defp routine_role(node, key, env) do
    case env.lookup.(key) do
      %{"control_flow" => %{"nodes" => nodes, "truncated" => false}} = a ->
        with_role(key, a, nodes, env) || part_role(node, nodes, env)

      _ ->
        nil
    end
  end

  # `withX(value)`: returns `this` or a new object of its own class whose
  # constructor gets each field of `this` as it is, but `value` for one.
  defp with_role(key, attributes, nodes, env) do
    class = key |> String.split("#") |> hd()
    raw = List.to_tuple(nodes)

    with [_] <- attributes["parameters"],
         [_ | _] = values <- for(%{"kind" => "return"} = n <- nodes, do: n["value"]),
         creates = values |> Enum.flat_map(&returned/1) |> Enum.uniq(),
         false <- :error in creates,
         [c] <- creates,
         %{"kind" => "create", "class" => ^class, "method" => init, "from" => from} <-
           elem(raw, c),
         names when names != nil <- stored(init, length(from), env.lookup),
         [name] <- changed(from, names) do
      {:with, name}
    else
      _ -> nil
    end
  end

  defp returned(%{"this" => true}), do: []
  defp returned(%{"node" => c}), do: [c]
  defp returned(%{"one_of" => vs}), do: Enum.flat_map(vs, &returned/1)
  defp returned(_value), do: [:error]

  # The attribute a constructor's arguments change: each is the field of
  # `this` it is stored in, but one, the parameter.
  defp changed(from, names) do
    Enum.zip(from, names)
    |> Enum.reduce_while([], fn
      {%{"field" => n, "of" => %{"this" => true}}, n}, acc -> {:cont, acc}
      {%{"parameter" => 0}, n}, acc -> {:cont, [n | acc]}
      _, _ -> {:halt, :error}
    end)
  end

  # A routine whose control flow uses a parameter only to call setters on
  # it (or on what they return): the attributes it sets of the object the
  # call gives it there.
  defp part_role(node, nodes, env) do
    raw = List.to_tuple(nodes)
    count = node |> Map.get("from") |> List.wrap() |> length()

    Enum.find_value(0..(count - 1)//1, fn p ->
      case set_by(raw, p, env) do
        [_ | _] = roles ->
          names = roles |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
          {:part, p, names, Enum.all?(roles, &match?({:add, _}, &1))}

        _ ->
          nil
      end
    end)
  end

  # The roles of the calls a routine makes on its parameter `p`, if it
  # uses it for nothing else.
  defp set_by(raw, p, env) do
    nodes = Tuple.to_list(raw)

    Enum.reduce_while(nodes, [], fn n, acc ->
      on? = of_parameter?(n["on"], p, raw, env, 0)
      role = if n["kind"] == "call" and on?, do: method_role(n["method"], env)

      cond do
        Enum.any?(n |> Map.get("from") |> List.wrap(), &of_parameter?(&1, p, raw, env, 0)) ->
          {:halt, :error}

        on? and match?({kind, _} when kind in [:set, :add], role) ->
          {:cont, acc ++ [role]}

        on? ->
          {:halt, :error}

        true ->
          {:cont, acc}
      end
    end)
  end

  defp of_parameter?(_value, _p, _raw, _env, depth) when depth > 64, do: false
  defp of_parameter?(%{"parameter" => p}, p, _raw, _env, _depth), do: true

  defp of_parameter?(%{"node" => j}, p, raw, env, depth) when is_integer(j) do
    n = elem(raw, j)

    n["kind"] == "call" and is_binary(n["method"]) and
      match?({kind, _} when kind in [:set, :add], method_role(n["method"], env)) and
      of_parameter?(n["on"], p, raw, env, depth + 1)
  end

  defp of_parameter?(%{"one_of" => vs}, p, raw, env, depth),
    do: Enum.any?(vs, &of_parameter?(&1, p, raw, env, depth + 1))

  defp of_parameter?(%{"computed" => vs}, p, raw, env, depth),
    do: Enum.any?(vs, &of_parameter?(&1, p, raw, env, depth + 1))

  defp of_parameter?(_value, _p, _raw, _env, _depth), do: false
end
