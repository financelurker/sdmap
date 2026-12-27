# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Constraints do
  @moduledoc """
  The application's own validation rules (Bean Validation, Jakarta and
  before): which `isValid` methods check a value with some annotations.

      record Order(@Sku String sku, @Valid Address address) {}

      void place(@Valid Order order)   // SkuValidator.isValid, …

  A constraint annotation names its validators (`@Constraint(validatedBy)`).
  It may stand on others, which then hold, too, and in the container of a
  repeated one (`@Sku.List`). The validator that checks a value is the one
  whose `isValid` takes its type; where several do, each is possible. With
  `@Valid`, the rules of the object follow: those on its class, its fields
  and its getters, its super types included, and on through further
  `@Valid`, also of the elements of a collection. The object may be of a
  class below the declared one, and one further inside may be missing, so
  those rules are only possible.

  The `groups` of a rule count: without any, it is of the default group.

  Not found: annotations of type arguments (`List<@Valid Item>`), which the map
  does not hold, validators that XML or a service names, and those of
  libraries. A `@GroupSequence` and `@ConvertGroup` are not read.

  A constraint on a method is for what it returns, unless its validator
  takes the parameters together (`Object[]`, or
  `@SupportedValidationTarget`). Constraints also hold for the methods that
  override or implement the one they are on.

  `index/1` reads each type once, and brings together what lies behind
  `@Valid` for types that refer to each other in one step.
  """

  alias SdmapJavaFlow.{Classes, Types}
  alias SdmapSdk.Element

  @constraint ["jakarta.validation.Constraint", "javax.validation.Constraint"]
  @valid ["jakarta.validation.Valid", "javax.validation.Valid"]
  @target [
    "jakarta.validation.constraintvalidation.SupportedValidationTarget",
    "javax.validation.constraintvalidation.SupportedValidationTarget"
  ]
  @default ["jakarta.validation.groups.Default", "javax.validation.groups.Default"]

  # The method of a rule, its groups, and whether it surely checks.
  @typep rule :: {String.t(), [String.t()], boolean()}

  @typedoc "The rules of some Java code."
  @opaque t :: %{
            java: Classes.t(),
            types: Types.t() | nil,
            validators: %{String.t() => [[Element.t()]]},
            rejecting: MapSet.t(String.t()),
            own: %{String.t() => [rule()]},
            behind: %{String.t() => [rule()]}
          }

  @typedoc "An `isValid` method, and whether it surely checks the value."
  @type check :: {Element.t(), boolean()}

  @doc "Reads the rules of all types."
  @spec index(Classes.t()) :: t()
  def index(java) do
    validators = validators(java)
    checks = for {_, several} <- validators, m <- Enum.concat(several), do: m
    rejecting = for m <- Enum.uniq(checks), rejects?(m), into: MapSet.new(), do: m.key

    index = %{
      java: java,
      types: nil,
      validators: validators,
      rejecting: rejecting,
      own: %{},
      behind: %{}
    }

    if index.validators == %{} do
      index
    else
      index = %{index | types: Types.new(java)}
      members = Map.new(java.types, fn {name, class} -> {name, members(java, class)} end)

      own =
        Map.new(members, fn {name, members} ->
          {name, members |> Enum.flat_map(&constraints(index, &1)) |> Enum.uniq() |> Enum.sort()}
        end)

      %{index | own: own, behind: behind(index, members, own)}
    end
  end

  @doc """
  The checks around a call of a method in the validation `groups` (`[]` for
  the default one): those of its parameters before it and those of what it
  returns after it, each sorted by the key of the check.
  """
  @spec of_method(t(), Element.t(), [String.t()]) :: %{before: [check()], after: [check()]}
  def of_method(%{validators: none}, _method, _groups) when none == %{},
    do: %{before: [], after: []}

  def of_method(index, method, groups) do
    methods = declarations(index.java, method)

    parameters =
      for m <- methods, {annotations, type, generic} <- parameters(m), reduce: [] do
        found -> merged(found, checks(index, annotations, type, generic, groups))
      end

    {together, returned} =
      for %{attributes: a} = m <- methods, reduce: [] do
        found ->
          own = checks(index, Classes.annotations(m), a["returns"], a["generic_returns"], groups)
          merged(found, own)
      end
      |> Enum.split_with(fn {check, _} -> together?(index.java, check) end)

    %{before: merged(parameters, together), after: returned}
  end

  @doc "The method and those further up whose constraints hold for it, too."
  @spec declarations(Classes.t(), Element.t()) :: [Element.t()]
  def declarations(java, method), do: [method | Classes.overridden(java, method)]

  @doc "The parameters of a method, each as its annotations, its type and its generic type or nil."
  @spec parameters(Element.t()) :: [{[map()], String.t(), String.t() | nil}]
  def parameters(%{attributes: a}) do
    types = a["parameters"] || []
    Enum.zip([a["parameter_annotations"] || [], types, a["generic_parameters"] || types])
  end

  @doc """
  The checks of an object of the declared `type` (`generic`: with its type
  arguments, or nil) itself, as with `@Valid`. If it is not `present?`, it
  may be null.
  """
  @spec of_object(t(), String.t(), String.t() | nil, [String.t()], boolean()) :: [check()]
  def of_object(index, type, generic, groups, present? \\ true) do
    for name <- named(index.java, type, generic), index.own != %{}, reduce: [] do
      found ->
        exact? = present? and name == type and below(index.types, name) == []
        own = for {key, of, sure?} <- index.own[name] || [], do: {key, of, sure? and exact?}
        rules = own ++ (index.behind[name] || [])
        merged(found, checked(index, rules, groups))
    end
  end

  @doc "Whether a check never lets a value pass: each way through it ends with `false`."
  @spec rejects?(t(), Element.t()) :: boolean()
  def rejects?(index, check), do: check.key in index.rejecting

  @doc "Whether each way through a method ends with `false`."
  @spec rejects?(Element.t()) :: boolean()
  def rejects?(check) do
    returns =
      for %{"kind" => "return"} = n <- get_in(check.attributes, ["control_flow", "nodes"]) || [],
          do: n["value"]

    Enum.uniq(returns) == [%{"constant" => "0"}]
  end

  defp checks(index, annotations, type, generic, groups) do
    object = if valid?(annotations), do: of_object(index, type, generic, groups, false), else: []
    index |> checked(constraints(index, {annotations, type, generic}), groups) |> merged(object)
  end

  defp together?(java, check) do
    class = java.types[check.key |> String.split("#", parts: 2) |> hd()]

    hd(check.attributes["parameters"]) == "java.lang.Object[]" or
      Enum.any?(Classes.annotations(class), fn a ->
        a["type"] in @target and
          Enum.any?(Classes.values(a, "value"), &(&1["constant"] == "PARAMETERS"))
      end)
  end

  @doc "Whether the annotations let the rules of the object count (`@Valid`)."
  @spec valid?([map()]) :: boolean()
  def valid?(annotations), do: Enum.any?(annotations, &(&1["type"] in @valid))

  ## Reading annotations

  # The `isValid` methods of the validators of each constraint annotation,
  # those of the constraints on it included.
  defp validators(java) do
    direct =
      for {name, type} <- java.types,
          constraint = Enum.find(Classes.annotations(type), &(&1["type"] in @constraint)),
          constraint != nil,
          into: %{} do
        above = for a <- Classes.annotations(type), do: a["type"]
        {name, {validator_methods(java, constraint), above}}
      end

    for {name, _} <- direct, [_ | _] = found <- [composed(direct, [name], [])], into: %{} do
      {name, found}
    end
  end

  # The validators, of which one checks, of a constraint and of each on it.
  defp composed(_direct, [], _seen), do: []

  defp composed(direct, [name | names], seen) do
    case if(name not in seen, do: direct[name]) do
      nil -> composed(direct, names, seen)
      {[], above} -> composed(direct, above ++ names, [name | seen])
      {methods, above} -> [methods | composed(direct, above ++ names, [name | seen])]
    end
  end

  defp validator_methods(java, constraint) do
    for %{"class" => name} <- Classes.values(constraint, "validatedBy"),
        class = java.types[name],
        class != nil,
        m <- Enum.find_value(Classes.hierarchy(java, class), [], &check_methods(java, &1)),
        do: m
  end

  defp check_methods(java, class) do
    found =
      Enum.filter(Classes.methods(java, class), fn %{attributes: a} = m ->
        access = a["access"] || []

        Classes.method_name(m) == "isValid" and length(a["parameters"] || []) == 2 and
          "bridge" not in access and "abstract" not in access
      end)

    if found != [], do: found
  end

  # What the rules of an object of a class stand on: the annotations with
  # the type of what they are for.
  defp members(java, class) do
    line = Classes.hierarchy(java, class)
    itself = for c <- line, do: {Classes.annotations(c), class.key, nil}

    fields =
      for c <- line,
          f <- c.attributes["fields"] || [],
          "static" not in (f["access"] || []),
          do: {f["annotations"] || [], f["type"], f["generic_type"]}

    getters =
      for c <- line,
          m <- Classes.methods(java, c),
          getter?(m),
          do: {Classes.annotations(m), m.attributes["returns"], m.attributes["generic_returns"]}

    Enum.reject(itself ++ fields ++ getters, &(elem(&1, 0) == []))
  end

  defp getter?(%{attributes: a} = m) do
    access = a["access"] || []

    a["parameters"] in [nil, []] and "static" not in access and "bridge" not in access and
      Classes.method_name(m) =~ ~r/\A(get|is)[^a-z]/
  end

  # The rules of the constraints among the annotations.
  defp constraints(index, {annotations, type, _generic}) do
    for a <- Enum.flat_map(annotations, &repeated/1),
        validators <- index.validators[a["type"]] || [],
        fitting = fitting(index.types, validators, type),
        m <- fitting,
        do: {m.key, groups(a), match?([_], fitting)}
  end

  defp repeated(annotation) do
    case for(%{"type" => _} = a <- Classes.values(annotation, "value"), do: a) do
      [] -> [annotation]
      inner -> inner
    end
  end

  defp groups(annotation),
    do: for(%{"class" => name} <- Classes.values(annotation, "groups"), do: name)

  # Of several validators, those that take the type; all if none does.
  defp fitting(_types, [_] = validators, _type), do: validators

  defp fitting(types, validators, type) do
    above = [type | supertypes(types, type)]

    case Enum.filter(validators, &(hd(&1.attributes["parameters"]) in above)) do
      [] -> validators
      found -> found
    end
  end

  defp supertypes(types, name), do: (Types.get(types, name) || %{supertypes: []}).supertypes
  defp below(types, name), do: (Types.get(types, name) || %{subtypes: []}).subtypes || []

  # The types of the map that a declared type names: itself, or those of
  # the elements of a collection or an array.
  defp named(java, type, generic) do
    for [name] <- Regex.scan(~r/[\w.$]+/, generic || type || ""),
        is_map_key(java.types, name),
        uniq: true,
        do: name
  end

  ## Behind `@Valid`

  # For each type the rules of an object of it or a class below it, and of
  # all that `@Valid` leads to from there, as possible ones. Types that
  # lead to each other have the same rules, so they are brought together
  # first and then taken from the inside out.
  defp behind(index, members, own) do
    graph = :digraph.new()

    for {name, _} <- members,
        kind <- [:object, :below],
        do: :digraph.add_vertex(graph, {kind, name})

    for {name, _} <- members,
        type <- [name | below(index.types, name)],
        do: :digraph.add_edge(graph, {:below, name}, {:object, type})

    for {name, members} <- members,
        {annotations, type, generic} <- members,
        valid?(annotations),
        to <- named(index.java, type, generic),
        do: :digraph.add_edge(graph, {:object, name}, {:below, to})

    groups = :digraph_utils.condensation(graph)

    found =
      for group <- :digraph_utils.postorder(groups), reduce: %{} do
        found ->
          rules = for {:object, name} <- group, {key, of, _} <- own[name], do: {key, of, false}

          inner =
            for next <- :digraph.out_neighbours(groups, group), next != group, do: found[next]

          Map.put(found, group, Enum.reduce(inner, MapSet.new(rules), &MapSet.union/2))
      end

    :digraph.delete(graph)
    :digraph.delete(groups)

    for {group, rules} <- found,
        MapSet.size(rules) > 0,
        {:below, name} <- group,
        into: %{},
        do: {name, Enum.sort(rules)}
  end

  ## Groups

  # The rules that count in the groups of a validation, as checks.
  defp checked(index, rules, groups) do
    active = Enum.flat_map(groups, &[&1 | supertypes(index.types, &1)])
    default? = groups == [] or Enum.any?(active, &(&1 in @default))

    for {key, of, sure?} <- rules,
        if(of == [],
          do: default?,
          else: Enum.any?(of, &(&1 in active or (default? and &1 in @default)))
        ),
        m = Classes.method(index.java, key),
        m != nil,
        do: {m, sure?}
  end

  # Each method once, sure if one of its checks is.
  defp merged(a, b) do
    (a ++ b)
    |> Enum.sort_by(fn {m, sure?} -> {m.key, not sure?} end)
    |> Enum.uniq_by(fn {m, _} -> m.key end)
  end
end
