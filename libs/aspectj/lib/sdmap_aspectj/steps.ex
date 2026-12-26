# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapAspectJ.Steps do
  @moduledoc """
  The places within methods at which advice runs that AspectJ weaves into
  classes while they load (see `SdmapAspectJ.LoadTime`): calls, new
  objects, fields that the code reads or writes, and the handlers of
  exceptions.

  What a pointcut says about a method, a field or an exception is decided
  once for each that the code names, however often it does. The class and
  the method of the code decide the rest.
  """

  alias SdmapAspectJ.{Advice, Pointcut, TypePattern}
  alias SdmapJavaArchive.{Descriptor, Weaving}
  alias SdmapJavaFlow.{Classes, Types}
  alias SdmapSdk.Element

  @typedoc "What the code names at a place."
  @type target :: {kind :: atom(), ref :: Weaving.ref() | String.t(), static :: boolean()}

  @typedoc "The places of the woven classes, by what they name and by the class."
  @opaque t :: %{
            by_class: %{String.t() => %{target() => [{Element.t(), Weaving.step()}]}},
            by_target: %{target() => [String.t()]},
            targets: %{target() => known()},
            points: %{SdmapSpec.Id.t() => Pointcut.prepared_method()},
            lookup: TypePattern.lookup()
          }

  # `returns` is what the place gives the code; `library` whether only the
  # code of a library tells the annotations of the method or field.
  @typep known :: %{place: Pointcut.prepared_place(), returns: String.t(), library: boolean()}

  @typedoc "A place where an advice runs: the method, the place in it, and whether surely."
  @type found :: {Element.t(), Weaving.step(), sure? :: boolean()}

  @doc """
  Indexes the places that `places` gives for the methods of the classes;
  `points` are those methods as join points.
  """
  @spec index(
          Classes.t(),
          Types.t(),
          [{Element.t(), [Element.t()]}],
          (Element.t() -> [Weaving.join_point()]),
          {%{SdmapSpec.Id.t() => Pointcut.prepared_method()}, Advice.throws()}
        ) :: t()
  def index(java, types, classes, places, {points, throws}) do
    by_class =
      for {class, methods} <- classes,
          found =
            for(m <- methods, p <- places.(m), do: {{p.kind, p.ref, p.static}, {m, step(p)}}),
          found != [],
          into: %{},
          do: {class.key, Enum.group_by(found, &elem(&1, 0), &elem(&1, 1))}

    by_target =
      for({class, found} <- by_class, {target, _} <- found, do: {target, class})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    %{
      by_class: by_class,
      by_target: by_target,
      targets: known(java, types, Map.keys(by_target), throws),
      points: points,
      lookup: &Types.get(types, &1)
    }
  end

  defp step(%{at: at, kind: kind}), do: %{at: at, front: kind == :handler}

  defp known(java, types, targets, throws) do
    above =
      for {kind, {owner, _, _}, _} <- targets, kind != :handler, uniq: true, into: %{} do
        class = java.types[owner]
        {owner, if(class, do: Classes.hierarchy(java, class), else: [])}
      end

    asked = for {:call, {_, _, _} = ref, _} <- targets, into: MapSet.new(), do: ref
    methods = declared(java, above, asked)
    points = Advice.join_points(java, methods |> Map.values() |> Enum.uniq(), throws)

    for {_, ref, _} = target <- targets,
        known = target(target, above, types, methods[ref] && points[methods[ref].id]),
        into: %{},
        do: {target, known}
  end

  # The methods that calls name, in the class itself or above it.
  defp declared(java, above, asked) do
    names = for {_, name, descriptor} <- asked, into: MapSet.new(), do: name <> descriptor

    found =
      for class <- above |> Map.values() |> Enum.concat() |> Enum.uniq_by(& &1.id),
          m <- Classes.methods(java, class),
          signature = Classes.signature(m),
          signature in names,
          into: %{},
          do: {{class.key, signature}, m}

    for {owner, name, descriptor} = ref <- asked,
        m = Enum.find_value(above[owner], &found[{&1.key, name <> descriptor}]),
        into: %{},
        do: {ref, m}
  end

  defp target({:handler, type, _}, _above, _types, _point) do
    place = Pointcut.place(%{kind: :handler, owner: type, static: false, member: nil})
    %{place: place, returns: "void", library: false}
  end

  defp target({:call, {owner, name, descriptor}, static?}, _above, types, point) do
    {:ok, {parameters, returns}} = Descriptor.method(descriptor)

    member =
      point ||
        Pointcut.method(%{
          name: name,
          parameters: parameters,
          returns: returns,
          modifiers: some(static?),
          annotations: []
        })

    %{
      place: Pointcut.place(%{kind: :call, owner: owner, static: static?, member: member}),
      returns: if(name == "<init>", do: owner, else: returns),
      library: point == nil and library?(owner, types)
    }
  end

  defp target({kind, {owner, name, descriptor}, static?}, above, types, _point) do
    {:ok, type} = Descriptor.field(descriptor)
    {field, declares} = declared_field(above[owner], name)
    modifiers = if field, do: field["access"] || [], else: some(static?)

    member =
      Pointcut.method(%{
        name: name,
        parameters: [],
        returns: type,
        modifiers: modifiers,
        annotations: field["annotations"] || [],
        throws: []
      })

    place = %{kind: kind, owner: owner, static: static?, member: member, declares: declares}

    # AspectJ leaves out the fields that the compiler of Java added.
    if not (is_list(modifiers) and "synthetic" in modifiers) do
      %{
        place: Pointcut.place(place),
        returns: if(kind == :get, do: type, else: "void"),
        library: field == nil and library?(owner, types)
      }
    end
  end

  # What the code that uses a method or field of a library tells of it.
  defp some(static?), do: {:some, if(static?, do: ["static"], else: [])}

  # A field in the class or above it, and the classes up to the one that
  # declares it.
  defp declared_field(classes, name) do
    case Enum.split_while(classes, &(field(&1, name) == nil)) do
      {_, []} -> {nil, nil}
      {below, [class | _]} -> {field(class, name), Enum.map(below ++ [class], & &1.key)}
    end
  end

  defp field(class, name),
    do: Enum.find(class.attributes["fields"] || [], &(&1["name"] == name))

  # The common types of the JDK have no annotations that matter here.
  defp library?(owner, types), do: not match?(%{complete: true}, Types.get(types, owner))

  @doc """
  The places at which an advice runs in the `classes`, each with whether
  the class is surely woven, sorted; and why some of them are not known.
  """
  @spec select(t(), Advice.t(), %{String.t() => TypePattern.outcome()}) ::
          {[found()], [String.t()]}
  def select(steps, advice, classes) do
    selected =
      for {target, %{place: place} = known} <- steps.targets,
          returned = returned(advice, target, known.returns, steps.lookup),
          returned != :no,
          pointcut = Pointcut.on_place(advice.pointcut, place, steps.lookup),
          not Pointcut.none?(pointcut),
          into: %{},
          do: {target, {pointcut, returned}}

    found =
      for {class, target} <- pairs(steps, advice, classes, selected),
          {pointcut, returned} = selected[target],
          pointcut = Pointcut.on_code(pointcut, class, steps.lookup, :step),
          not Pointcut.none?(pointcut),
          {method, step} <- steps.by_class[class][target],
          outcome = Pointcut.match(pointcut, steps.points[method.id]),
          outcome != :no,
          do: {method, step, outcome, [outcome, returned, classes[class]] == [:yes, :yes, :yes]}

    reasons = for {_, _, {_, reason}, _} <- found, uniq: true, do: reason

    found =
      for {m, at, o, sure?} <- found,
          not match?({:unresolved, _}, o),
          uniq: true,
          do: {m, at, sure?}

    {Enum.sort_by(found, fn {m, step, _} -> {m.key, step.at} end),
     Enum.sort(reasons) ++ library(steps, advice)}
  end

  # Where the pointcut leaves out classes, their places are not asked.
  defp pairs(steps, advice, classes, selected) do
    asked =
      for {class, _} <- classes,
          is_map_key(steps.by_class, class),
          pointcut = Pointcut.on_code(advice.pointcut, class, steps.lookup, :step),
          not Pointcut.none?(pointcut),
          into: MapSet.new(),
          do: class

    if MapSet.size(asked) == map_size(steps.by_class) do
      for {target, _} <- selected, class <- steps.by_target[target], do: {class, target}
    else
      for class <- asked,
          {target, _} <- steps.by_class[class],
          is_map_key(selected, target),
          do: {class, target}
    end
  end

  # At a handler, AspectJ only weaves advice that runs before it.
  defp returned(%{phase: phase}, {:handler, _, _}, _returns, _lookup),
    do: if(phase == "before", do: :yes, else: :no)

  defp returned(%{phase: "after_returning"} = advice, _target, returns, lookup),
    do: Advice.returned(advice, returns, lookup)

  defp returned(_advice, _target, _returns, _lookup), do: :yes

  # A library's methods may have the annotation that the pointcut asks for.
  defp library(steps, advice) do
    if Enum.any?(steps.targets, fn {_, known} -> known.library end) and
         Pointcut.library_annotations?(advice.pointcut, steps.lookup),
       do: ["the annotations of the methods of libraries are not known"],
       else: []
  end
end
