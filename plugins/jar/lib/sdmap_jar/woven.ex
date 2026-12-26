# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Woven do
  @moduledoc """
  The advice that AspectJ's compiler wove into the classes of an artifact,
  as `intercepts` links with `mechanism: weaving` (see the specification's
  "Cross-cutting behaviour").

  `SdmapJavaArchive.Weaving` finds the calls of the advice in the class
  files. The pointcut says whether one stands for the execution of the
  method (`decide/2`): `execution` does, `call`, `get`, `set` or `handler`
  do not, and one that may be both, such as `@annotation(Audited)`, does
  where the call is before, after or round all of the method's code. Advice
  at a place within a method stays a call there.

  The compiler has decided where an aspect applies, so the links are sure,
  but for those with a test that only the run decides, as for `if()` or
  `cflow()`: they are heuristic. Where a method has several, `order` counts
  them from the outside in, as they are woven.

  An advice of an aspect that is not among the classes of the artifact
  stays in the code, as a call of a method that the map does not hold.
  """

  alias SdmapAspectJ.{Advice, Pointcut}
  alias SdmapJavaArchive.{Descriptor, Weaving}
  alias SdmapJavaFlow.{Classes, Types}
  alias SdmapSdk.{Aspect, Element, Link, Steps}

  @annotations "org.aspectj.lang.annotation."

  @typedoc "An advice of an aspect, what its pointcut selects, and the source lines of its code."
  @type advice :: %{
          aspect: String.t(),
          method: Weaving.ref(),
          params: [String.t()],
          selects: :execution | :within | :any,
          lines: MapSet.t(pos_integer()),
          advice: Advice.t() | Advice.unread()
        }

  @doc "The advice of the aspects among the classes of a source, by aspect."
  @spec advice(String.t(), [SdmapJavaArchive.ClassFile.t()]) :: %{String.t() => [advice()]}
  def advice(source, classes) do
    java =
      Classes.index(
        for(class <- classes, do: unit(source, class)),
        for(c <- classes, m <- c.methods, annotated?(m), do: function(source, c, m))
      )

    aspects =
      for %{woven: %{}, name: name} <- classes,
          Advice.aspect?(java, java.types[name], &find/2),
          do: java.types[name]

    methods = for c <- classes, m <- c.methods, annotated?(m), into: %{}, do: {ref(c, m), m}
    {read, failed} = Advice.read(java, aspects, &find/2)

    (read ++ Enum.map(failed, &elem(&1, 0)))
    |> Enum.map(fn advice ->
      ref = reference(advice.method.key)

      %{
        aspect: advice.aspect.key,
        method: ref,
        params: params(elem(ref, 2)),
        selects: if(advice[:pointcut], do: Pointcut.selects(advice.pointcut), else: :any),
        lines: lines(methods[ref]),
        advice: advice
      }
    end)
    |> Enum.group_by(& &1.aspect)
  end

  # As the map has them, with what `SdmapAspectJ.Advice` reads.
  defp unit(source, class) do
    Element.new("unit", source, class.name,
      attributes: %{
        "super" => class.super,
        "interfaces" => class.interfaces,
        "annotations" => class.annotations
      }
    )
  end

  defp function(source, class, method) do
    Element.new("function", source, class.name <> "#" <> method.name <> method.descriptor,
      parent: SdmapSpec.Id.element_id("unit", source, class.name),
      attributes: %{
        "descriptor" => method.descriptor,
        "annotations" => method.annotations,
        "parameter_names" => method.parameter_names
      }
    )
  end

  defp annotated?(method),
    do: Enum.any?(method.annotations, &String.starts_with?(&1["type"], @annotations))

  defp find(annotations, type), do: Enum.filter(annotations, &(&1["type"] == type))

  defp ref(class, method), do: {class.name, method.name, method.descriptor}

  defp reference(key) do
    [class, rest] = String.split(key, "#", parts: 2)
    [name, descriptor] = String.split(rest, "(", parts: 2)
    {class, name, "(" <> descriptor}
  end

  defp params(descriptor) do
    case Descriptor.method(descriptor) do
      {:ok, {params, _returns}} -> params
      :error -> []
    end
  end

  defp lines(%{control_flow: %{"nodes" => nodes}}),
    do: for(%{"line" => line} <- nodes, into: MapSet.new(), do: line)

  defp lines(_method), do: MapSet.new()

  @doc "Whether a call of advice stands for the execution of the method, and of which advice it is."
  @spec decide(%{String.t() => [advice()]}, Weaving.advice()) ::
          {:execution, Weaving.ref()} | :within
  def decide(advice, call) do
    with [%{selects: selects, method: method}] <-
           advice |> Map.get(call.aspect, []) |> called(call),
         true <- selects == :execution or (selects == :any and call.place != :within),
         false <- call.kind == :around and call.place == :within do
      {:execution, method}
    else
      _ -> :within
    end
  end

  defp called(advice, %{aspect: aspect, method: {:copy, descriptor, lines}}) do
    # A copy takes what the method has, the aspect, and what the advice
    # takes.
    taken = params(descriptor)

    found =
      for %{advice: %{phase: "around"}} = a <- advice,
          length(a.params) < length(taken),
          Enum.take(taken, -length(a.params) - 1) == [aspect | a.params],
          do: a

    case found do
      [_, _ | _] -> Enum.filter(found, fn a -> Enum.any?(lines, &(&1 in a.lines)) end)
      _ -> found
    end
  end

  defp called(advice, %{method: {_class, name, descriptor}}),
    do: for(%{method: {_, ^name, ^descriptor}} = a <- advice, do: a)

  @doc """
  The classes without those that the compiler added: the closures that no
  code uses any more, and the interfaces that mark classes for an aspect.
  """
  @spec without_helpers([SdmapJavaArchive.ClassFile.t()]) :: [SdmapJavaArchive.ClassFile.t()]
  def without_helpers(classes) do
    used =
      for %{woven: %{closures: used}} = class <- classes,
          into: %{},
          do: {class.name, MapSet.new(used)}

    Enum.reject(classes, &(Weaving.marker?(&1.name) or unused_closure?(&1.name, used)))
  end

  defp unused_closure?(name, used) do
    case Weaving.closure(name) do
      {class, number} -> is_map_key(used, class) and number not in used[class]
      nil -> false
    end
  end

  @doc """
  The links of the woven advice, and the elements with the steps at which
  it goes on to the method (`proceed()`).
  """
  @spec links([Element.t()], [SdmapJavaArchive.ClassFile.t()], %{String.t() => [advice()]}) ::
          {[Element.t()], [Link.t()]}
  def links(elements, _classes, advice) when advice == %{}, do: {elements, []}

  def links(elements, classes, advice) do
    functions = for %Element{type: "function"} = e <- elements, into: %{}, do: {e.key, e}

    {advices, elements} =
      proceeding(
        elements,
        for {_aspect, all} <- Enum.sort(advice),
            %{advice: a} <- all,
            m = functions[a.method.key] do
          Map.merge(%{pointcut: nil, proceeds: nil}, %{a | method: m})
        end
      )

    by_ref = Map.new(advices, &{reference(&1.method.key), &1})

    links =
      for %{woven: %{advice: woven}} = class <- classes,
          {{name, descriptor}, round} <- woven,
          to = functions[class.name <> "#" <> name <> descriptor],
          link <- round(to, round, by_ref),
          do: link

    {elements, links}
  end

  @doc """
  The advice with whether its code goes on to the method (`proceeds`), and
  the elements with the steps at which it does.
  """
  @spec proceeding([Element.t()], [Advice.t()]) :: {[Advice.t()], [Element.t()]}
  def proceeding(elements, advices) do
    java =
      Classes.index(
        Enum.filter(elements, &(&1.type == "unit")),
        Enum.filter(elements, &(&1.type == "function"))
      )

    {advices, places} = Advice.proceeds(java, Types.new(java), advices)
    {advices, Enum.map(elements, &with_steps(&1, places[&1.id]))}
  end

  defp round(to, round, by_ref) do
    for {%{method: ref, conditional: conditional}, i} <- Enum.with_index(round, 1),
        a = by_ref[ref] do
      link(a, to.id, order: if(match?([_, _ | _], round), do: i), heuristic: conditional)
    end
  end

  @doc "The link of a woven advice to a method; `opts` as for `SdmapSdk.Aspect.intercepts/3`."
  @spec link(Advice.t(), SdmapSpec.Id.t(), keyword()) :: Link.t()
  def link(advice, to, opts) do
    Aspect.intercepts(
      advice.method.id,
      to,
      [
        phase: advice.phase,
        mechanism: "weaving",
        binding: "pattern",
        pattern: advice.expression,
        proceeds: advice.proceeds
      ] ++ opts
    )
  end

  defp with_steps(element, nil), do: element

  defp with_steps(element, nodes) do
    steps = for i <- nodes, do: %{"layer" => "java", "kind" => "proceed", "nodes" => [i]}
    {steps, _none} = Steps.join(Map.get(element.attributes, "steps", []), steps)
    %{element | attributes: Map.put(element.attributes, "steps", steps)}
  end
end
