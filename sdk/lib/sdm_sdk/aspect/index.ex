# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSdk.Aspect.Index do
  @moduledoc """
  Where cross-cutting behaviour runs, in both directions (see the
  specification's "Cross-cutting behaviour"), so that every reader
  applies the same rules:

    * forward, `places/2`: the methods (or the contract) that an
      `intercepts` link stands for;
    * backward, `interceptors/2`: the `intercepts` links that apply to a
      method or a contract.

  A link to a method or a contract stands for itself. A link to any other
  element stands for the methods within it (its descendants) and within
  what it `represents`, as `represents` does. A `scope` narrows that:
  with `represented_by`, to the methods of classes that a component with
  all these attribute values represents, such as the Spring beans in a
  package; with `methods`, to the methods that `counts?/2` keeps, such as
  those a proxy reaches.

  The index holds no order of its own: `interceptors/2` gives links sorted
  by `SdmSdk.Link.sort_key/1`, `places/2` ids sorted.
  """

  alias SdmSdk.{Element, Link}

  @contracts ~w(operation channel dataset trigger)

  @enforce_keys [:by_id, :children, :represents, :represented_by, :methods, :contracts]
  defstruct @enforce_keys

  @typedoc "The index of a map's `intercepts` links."
  @type t :: %__MODULE__{
          by_id: %{String.t() => Element.t()},
          children: %{String.t() => [String.t()]},
          represents: %{String.t() => [String.t()]},
          represented_by: %{String.t() => [String.t()]},
          methods: %{String.t() => [Link.t()]},
          contracts: %{String.t() => [Link.t()]}
        }

  @doc "The index of the `intercepts` links among `links`, over the elements `by_id`."
  @spec new(%{String.t() => Element.t()}, [Link.t()]) :: t()
  def new(by_id, links) do
    {represents, represented_by} =
      for %Link{type: "represents", from: f, to: t} <- links, reduce: {%{}, %{}} do
        {down, up} -> {add(down, f, t), add(up, t, f)}
      end

    children =
      for %Element{parent: p, id: id} when p != nil <- Map.values(by_id),
          reduce: %{},
          do: (acc -> add(acc, p, id))

    index = %__MODULE__{
      by_id: by_id,
      children: children,
      represents: represents,
      represented_by: represented_by,
      methods: %{},
      contracts: %{}
    }

    intercepts = for %Link{type: "intercepts"} = l <- links, do: l

    {methods, contracts} =
      Enum.reduce(intercepts, {%{}, %{}}, fn l, {methods, contracts} ->
        if contract?(by_id[l.to]) do
          {methods, add(contracts, l.to, l)}
        else
          {Enum.reduce(places(index, l), methods, &add(&2, &1, l)), contracts}
        end
      end)

    %{index | methods: sort_links(methods), contracts: sort_links(contracts)}
  end

  @doc """
  The ids of the places that an `intercepts` link stands for: the
  contract it leads to, or the methods, sorted.
  """
  @spec places(t(), Link.t()) :: [String.t()]
  def places(%__MODULE__{} = index, %Link{to: to} = link) do
    if contract?(index.by_id[to]) do
      [to]
    else
      index
      |> methods_in(to)
      |> Enum.filter(&in_scope?(index, &1, link.attributes["scope"]))
      |> Enum.sort()
    end
  end

  @doc """
  The `intercepts` links that apply to a method or a contract, sorted by
  `SdmSdk.Link.sort_key/1`.
  """
  @spec interceptors(t(), String.t()) :: [Link.t()]
  def interceptors(%__MODULE__{} = index, id),
    do: Map.get(index.methods, id) || Map.get(index.contracts, id, [])

  ## Walking

  defp methods_in(index, id), do: walk([id], index, %{}, [])

  defp walk([], _index, _seen, acc), do: acc

  defp walk([id | rest], index, seen, acc) do
    if Map.has_key?(seen, id) do
      walk(rest, index, seen, acc)
    else
      seen = Map.put(seen, id, true)
      next = Map.get(index.children, id, []) ++ Map.get(index.represents, id, [])
      acc = if match?(%{type: "method"}, index.by_id[id]), do: [id | acc], else: acc
      walk(next ++ rest, index, seen, acc)
    end
  end

  defp in_scope?(_index, _method, nil), do: true

  defp in_scope?(index, method, scope) when is_map(scope) do
    represented_by = scope["represented_by"]
    methods = scope["methods"]

    (represented_by != nil or methods != nil) and
      (represented_by == nil or represented?(index, method, represented_by)) and
      (methods == nil or counts?(index.by_id[method], methods))
  end

  defp in_scope?(_index, _method, _scope), do: false

  defp represented?(index, method, wanted) when map_size(wanted) > 0 do
    case index.by_id[method] do
      %{parent: class} when class != nil ->
        index.represented_by
        |> Map.get(class, [])
        |> Enum.any?(&matches?(index.by_id[&1], wanted))

      _ ->
        false
    end
  end

  defp represented?(_index, _method, _wanted), do: false

  @doc """
  Whether a method counts under the rules of `scope.methods`: its
  `access` has none of `access_none` and, if given, one of `access_any`;
  with `initializers: false` it is no constructor or static initializer.
  """
  @spec counts?(Element.t(), map()) :: boolean()
  def counts?(%Element{type: "method"} = method, rules) when is_map(rules) do
    access = method.attributes["access"]

    rules != %{} and
      not (rules["initializers"] == false and initializer?(method)) and
      none?(access, rules["access_none"]) and
      any?(access, rules["access_any"])
  end

  def counts?(_element, _rules), do: false

  defp none?(_access, nil), do: true
  defp none?(nil, _values), do: true
  defp none?(access, values), do: not Enum.any?(values, &(&1 in access))

  defp any?(_access, nil), do: true
  defp any?(nil, _values), do: false
  defp any?(access, values), do: Enum.any?(values, &(&1 in access))

  # A constructor or static initializer: for Java, `<init>` or `<clinit>`.
  defp initializer?(%Element{key: key}) do
    case String.split(key, "#", parts: 2) do
      [_, "<init>" <> _] -> true
      [_, "<clinit>" <> _] -> true
      _ -> false
    end
  end

  defp matches?(%Element{type: "component", attributes: a}, wanted),
    do: Enum.all?(wanted, fn {k, v} -> a[k] == v end)

  defp matches?(_element, _wanted), do: false

  defp contract?(%Element{type: type}), do: type in @contracts
  defp contract?(_), do: false

  defp add(map, key, value), do: Map.update(map, key, [value], &[value | &1])

  defp sort_links(map),
    do: Map.new(map, fn {k, ls} -> {k, ls |> Enum.uniq() |> Enum.sort_by(&Link.sort_key/1)} end)
end
