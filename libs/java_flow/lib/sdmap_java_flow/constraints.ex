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

  What lies behind `@Valid` is not written out for each method: a method gets
  the object that it validates (`t:object/0`), and `objects/2` says once for
  each object what its validation checks and which objects it goes on to. So
  the result grows with the types and the places of `@Valid`, not with methods
  times rules.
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
            next: %{String.t() => [String.t()]},
            before: %{String.t() => [String.t()]},
            ruled: MapSet.t(String.t())
          }

  @typedoc """
  The validation of an object of a type, or of a class below it, in the
  groups, sorted (`[]` for the default one).
  """
  @type object :: {:object, String.t(), [String.t()]}

  @typedoc """
  An `isValid` method, or an object with all that its validation checks, and
  whether it surely runs.
  """
  @type check :: {Element.t() | object(), boolean()}

  @typedoc """
  What the validation of an object runs: its own checks, sorted by key, then
  the objects that it goes on to, sorted. `rejects` says whether one of these
  checks, or of those further on, never lets a value pass: `:never` if the
  object surely does not pass, `:possible` if it may not, or nil.
  """
  @type validation :: %{checks: [check()], rejects: :never | :possible | nil}

  @doc "Reads the rules of all types, which `SdmapJavaFlow.Types.new/1` describes."
  @spec index(Classes.t(), Types.t()) :: t()
  def index(java, types) do
    validators = validators(java)
    checks = for {_, several} <- validators, m <- Enum.concat(several), do: m
    rejecting = for m <- Enum.uniq(checks), rejects?(m), into: MapSet.new(), do: m.key

    index = %{
      java: java,
      types: nil,
      validators: validators,
      rejecting: rejecting,
      own: %{},
      next: %{},
      before: %{},
      ruled: MapSet.new()
    }

    if index.validators == %{} do
      index
    else
      index = %{index | types: types}
      members = Map.new(java.types, fn {name, class} -> {name, members(java, class)} end)

      own =
        Map.new(members, fn {name, members} ->
          {name, members |> Enum.flat_map(&constraints(index, &1)) |> Enum.uniq() |> Enum.sort()}
        end)

      next = next(index, members, own)

      before =
        for({name, names} <- next, to <- names, do: {to, name})
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

      ruled = for {name, [_ | _]} <- own, do: name
      %{index | own: own, next: next, before: before, ruled: leading(ruled, before)}
    end
  end

  @doc """
  The checks around a call of a method in the validation `groups` (`[]` for
  the default one): those of its parameters before it and those of what it
  returns after it, each sorted by the key of the check, with the objects
  behind `@Valid` last.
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

  @doc "Whether an annotation is a constraint: one of the standard or one that says so itself."
  @spec constraint?(Classes.t(), map()) :: boolean()
  def constraint?(java, %{"type" => type}) do
    own = java.types[type]

    type =~ ~r/\A(jakarta|javax)\.validation\.constraints\./ or
      (own != nil and Enum.any?(Classes.annotations(own), &(&1["type"] in @constraint)))
  end

  @doc """
  The objects of the declared `type` (`generic`: with its type arguments, or
  nil) that are validated, as with `@Valid`, with those of the elements of a
  collection. If an object is not `present?`, it may be null. A type without
  a rule on it or behind it gives none.
  """
  @spec of_object(t(), String.t(), String.t() | nil, [String.t()], boolean()) :: [check()]
  def of_object(index, type, generic, groups, present? \\ true) do
    for name <- named(index.java, type, generic),
        name in index.ruled,
        do: {{:object, name, selection(groups)}, present? and name == type}
  end

  # The default group is the same as none.
  defp selection(groups) do
    groups = groups |> Enum.uniq() |> Enum.sort()
    if groups != [] and Enum.all?(groups, &(&1 in @default)), do: [], else: groups
  end

  @doc """
  What the validation of each of the `objects` runs, and of those that it
  goes on to. An object for which no rule counts in its groups is left out.
  """
  @spec objects(t(), [object()]) :: %{object() => validation()}
  def objects(index, objects) do
    objects
    |> Enum.group_by(fn {:object, _, groups} -> groups end, fn {:object, name, _} -> name end)
    |> Enum.flat_map(fn {groups, names} -> validations(index, groups, names) end)
    |> Map.new()
  end

  defp validations(index, groups, names) do
    counts? = counting(index, groups)
    rules = for {name, rules} <- index.own, own = Enum.filter(rules, counts?), do: {name, own}
    ruled = leading(for({name, [_ | _]} <- rules, do: name), index.before)
    rules = Map.new(rules)

    rejecting =
      for({name, own} <- rules, Enum.any?(own, &(elem(&1, 0) in index.rejecting)), do: name)
      |> leading(index.before)

    for name <- names |> leading(index.next) |> Enum.sort(), name in ruled do
      next = index.next |> Map.get(name, []) |> Enum.filter(&(&1 in ruled))
      {checks, never?} = own_checks(index, name, rules[name])
      checks = checks ++ Enum.map(next, &{{:object, &1, groups}, false})
      {{:object, name, groups}, %{checks: checks, rejects: rejects(never?, name in rejecting)}}
    end
  end

  defp rejects(true, _behind?), do: :never
  defp rejects(false, behind?), do: if(behind?, do: :possible)

  # The checks of a class for its rules, and whether one of them never lets an
  # object pass.
  defp own_checks(index, name, rules) do
    # An object of a class below may have another check for a rule on the class.
    exact? = below(index.types, name) == []
    checks = for {check, sure?} <- checked(index, rules), do: {check, sure? and exact?}
    {checks, Enum.any?(checks, fn {check, sure?} -> sure? and rejects?(index, check) end)}
  end

  # The names, and all that lead to them along `edges`.
  defp leading(names, edges), do: leading(names, edges, MapSet.new(names))
  defp leading([], _edges, seen), do: seen

  defp leading([name | names], edges, seen) do
    new = edges |> Map.get(name, []) |> Enum.reject(&(&1 in seen)) |> Enum.uniq()
    leading(new ++ names, edges, Enum.into(new, seen))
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
    rules = Enum.filter(constraints(index, {annotations, type, generic}), counting(index, groups))
    index |> checked(rules) |> merged(object)
  end

  defp together?(_java, {:object, _, _}), do: false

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

  # For each type the others whose objects are validated with one of it, or
  # instead of it: those that `@Valid` leads to, and the classes below it that
  # add something of their own to its rules.
  defp next(index, members, own) do
    inside =
      Map.new(members, fn {name, members} ->
        names =
          for {annotations, type, generic} <- members,
              valid?(annotations),
              to <- named(index.java, type, generic),
              uniq: true,
              do: to

        {name, names}
      end)

    for {name, names} <- inside, into: %{} do
      adding =
        for class <- below(index.types, name),
            is_map_key(own, class),
            own[class] -- own[name] != [] or inside[class] -- names != [],
            do: class

      {name, (names ++ adding) |> Enum.uniq() |> List.delete(name) |> Enum.sort()}
    end
  end

  ## Groups

  # Whether a rule counts in the groups of a validation.
  defp counting(index, groups) do
    active = MapSet.new(Enum.flat_map(groups, &[&1 | supertypes(index.types, &1)]))
    default? = groups == [] or Enum.any?(@default, &(&1 in active))

    fn
      {_key, [], _sure?} -> default?
      {_key, of, _sure?} -> Enum.any?(of, &(&1 in active or (default? and &1 in @default)))
    end
  end

  # Rules as checks, each method once.
  defp checked(index, rules) do
    for({key, _of, sure?} <- rules, m = Classes.method(index.java, key), m != nil, do: {m, sure?})
    |> merged([])
  end

  # Each check once, sure if one of its rules is.
  defp merged(a, b) do
    (a ++ b)
    |> Enum.sort_by(fn {check, sure?} -> {place(check), not sure?} end)
    |> Enum.uniq_by(fn {check, _} -> place(check) end)
  end

  defp place({:object, name, groups}), do: {1, name, groups}
  defp place(method), do: {0, method.key}
end
