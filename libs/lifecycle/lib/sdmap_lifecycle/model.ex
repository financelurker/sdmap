# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.Model do
  @moduledoc """
  What the evaluation reads of a map, indexed once: the fields of objects
  that a dataset stores, the accesses of each function and its calls.

  A field is known by the class that declares it. Followed are the fields
  that hold one of a list of values: those whose stored `values` the map
  has, and those of a type whose constants some code asks for (`when`). Of a
  new object, the key and the version count too, as they tell whether to
  save it creates a record.
  """

  alias SdmapReach.{CallTargets, Interceptions}
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.{Element, Link}

  @enforce_keys [
    :by_id,
    :fields,
    :columns,
    :stored_in,
    :followed,
    :followed_in,
    :stored,
    :written_on,
    :keys,
    :accesses,
    :callees,
    :steps,
    :index,
    :certain,
    :passing
  ]
  defstruct @enforce_keys

  @typedoc "A field: the class that declares it, and its name."
  @type field :: {String.t(), String.t()}

  @typedoc "An access of a function to a dataset: a `reads` or `writes` link."
  @type access :: %{
          dataset: String.t(),
          does: [does()],
          nodes: [non_neg_integer()],
          possible: boolean()
        }

  @typedoc """
  What an access does to one object or record: any of `kinds`, or, if the map
  does not tell, none of them.
  """
  @type does :: %{
          kinds: [String.t()],
          object: map() | nil,
          where: [map()] | nil,
          if_unset: [String.t()] | nil,
          result?: boolean()
        }

  @type t :: %__MODULE__{}

  @spec new([Element.t()], [Link.t()], CallTargets.t(), %{String.t() => Element.t()}) :: t()
  def new(elements, links, targets, by_id) do
    of = Enum.group_by(links, & &1.type)
    maps = for l <- of["maps"] || [], l.attributes["collection"] != true, do: l
    mapped = mapped(maps, by_id)
    asked = asked(elements)
    types = types(elements, mapped)

    # Whether a field holds one of a list of values.
    followed =
      for {field, _class, _name, entry, dataset} <- mapped,
          entry["values"] != nil or types[field] in asked,
          uniq: true,
          do: {dataset, field}

    columns =
      for {field, _, _, e, dataset} <- mapped, into: %{}, do: {{dataset, field}, e["column"]}

    intercepting = Map.get(of, "intercepts", []) ++ Map.get(of, "represents", [])

    %__MODULE__{
      by_id: by_id,
      fields: fields(mapped, followed),
      columns: columns,
      stored_in:
        for(
          {dataset, field} <- followed,
          column = columns[{dataset, field}],
          into: %{},
          do: {{dataset, column}, field}
        ),
      followed: Enum.group_by(Enum.sort(followed), &elem(&1, 0), &elem(&1, 1)),
      followed_in: Enum.group_by(Enum.sort(followed), &elem(&1, 1), &elem(&1, 0)),
      stored: stored(mapped),
      written_on: written_on(mapped),
      keys: marked(mapped),
      accesses: accesses(Map.get(of, "reads", []) ++ Map.get(of, "writes", [])),
      callees:
        for(
          %{to: to} = l <- of["calls"] || [],
          callee = by_id[to],
          do: {l.from, {callee.key, to}}
        )
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
        |> Map.new(fn {from, of} -> {from, Map.new(of)} end),
      steps: CallTargets.steps(targets, links, by_id, Interceptions.places(by_id, links)),
      index: Index.new(by_id, intercepting),
      certain: CallTargets.certain(targets),
      passing: CallTargets.passing(targets)
    }
  end

  @doc "Whether an operation writes the field of an object to its record."
  @spec writes?(t(), String.t(), String.t(), field()) :: boolean()
  def writes?(model, operation, dataset, field),
    do: operation in Map.get(model.written_on, {dataset, field}, [operation])

  # Each stored field, with the class that the link starts at.
  defp mapped(maps, by_id) do
    for l <- Enum.sort_by(maps, &Link.sort_key/1),
        class = by_id[l.from],
        %{"field" => name, "column" => _} = entry <- l.attributes["fields"] || [],
        do: {{entry["declared_in"] || class.key, name}, class.key, name, entry, l.to}
  end

  # The classes whose constants some code asks for.
  defp asked(elements) do
    for %{attributes: %{"control_flow" => %{"edges" => edges}}} <- elements,
        %{"when" => test} <- edges,
        %{"static" => constant} <- test["in"] || test["not_in"],
        into: MapSet.new(),
        do: constant |> String.split("#") |> hd()
  end

  # The fields that count, by each class that has them.
  defp fields(mapped, followed) do
    followed = MapSet.new(followed, &elem(&1, 1))

    for {{_, name} = field, class, _, entry, _} <- mapped,
        field in followed or entry["key"] == true or entry["version"] == true,
        key <- [{class, name}, field],
        into: %{},
        do: {key, field}
  end

  # The type of each field of the classes that are mapped.
  defp types(elements, mapped) do
    classes =
      for {{owner, _}, class, _, _, _} <- mapped, c <- [owner, class], into: MapSet.new(), do: c

    for %{type: "unit", key: class, attributes: %{"fields" => fields}} <- elements,
        class in classes,
        %{"name" => name, "type" => type} <- fields,
        into: %{},
        do: {{class, name}, type}
  end

  # One name for the constants of all classes that a column stores the same
  # way, by field.
  defp stored(mapped) do
    texts =
      for {field, _, _, %{"values" => values, "column" => column}, dataset} <- mapped,
          %{"value" => %{"static" => constant}, "stored" => text} <- values,
          do: {{dataset, column, text}, {field, constant}}

    for {_, same} <- Enum.group_by(texts, &elem(&1, 0), &elem(&1, 1)),
        first = same |> Enum.map(&elem(&1, 1)) |> Enum.min(),
        {field, constant} <- same,
        constant != first,
        reduce: %{} do
      stored -> Map.update(stored, field, %{constant => first}, &Map.put(&1, constant, first))
    end
  end

  # The operations that write a field, by dataset and field, if not each does.
  defp written_on(mapped) do
    for {field, _, _, %{"written_on" => on}, dataset} <- mapped,
        into: %{},
        do: {{dataset, field}, on}
  end

  # By dataset, the fields of the key and the version: `{field, name, key?, generated?}`.
  defp marked(mapped) do
    for(
      {field, _, name, entry, dataset} <- mapped,
      entry["key"] || entry["version"],
      uniq: true,
      do: {dataset, {field, name, entry["key"] == true, entry["generated"] == true}}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp accesses(links) do
    links
    |> Enum.sort_by(&Link.sort_key/1)
    |> Enum.group_by(& &1.from, fn l ->
      %{
        dataset: l.to,
        does: does(l),
        nodes: l.attributes["nodes"] || [],
        possible: l.attributes["runs"] == "possible"
      }
    end)
  end

  defp does(%Link{attributes: %{"operations" => operations}}) do
    operations
    |> Enum.group_by(&{&1["object"], &1["where"]})
    |> Enum.sort()
    |> Enum.map(fn {{object, where}, several} ->
      %{
        kinds: several |> Enum.map(& &1["operation"]) |> Enum.sort(),
        object: object,
        where: where,
        if_unset: Enum.find_value(several, & &1["if_unset"]),
        result?: Enum.any?(several, &(&1["result"] == "object"))
      }
    end)
  end

  defp does(%Link{type: type}) do
    kinds = if type == "reads", do: ["read"], else: []
    [%{kinds: kinds, object: nil, where: nil, if_unset: nil, result?: false}]
  end
end
