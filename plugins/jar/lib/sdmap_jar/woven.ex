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
  at a place within a method gets a link with the steps of the method that
  it runs at (`scope.nodes`), one for all, also with the execution.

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
          handler: boolean(),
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
        handler: advice[:pointcut] != nil and "handler" in Pointcut.unsupported(advice.pointcut),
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

  @doc "What a call of advice stands for, and of which advice it is (`t:SdmapJavaArchive.Weaving.decide/0`)."
  @spec decide(%{String.t() => [advice()]}, Weaving.advice()) ::
          {:execution, Weaving.ref()}
          | {:within, Weaving.ref(), :before | :after | :around | :handler}
          | :unknown
  def decide(advice, call) do
    case advice |> Map.get(call.aspect, []) |> called(call) do
      [%{method: method} = found] ->
        if execution?(found.selects, call),
          do: {:execution, method},
          else: {:within, method, side(found)}

      _ ->
        :unknown
    end
  end

  defp execution?(:execution, call), do: call.kind != :around or call.place != :within
  defp execution?(:any, call), do: call.place != :within
  defp execution?(:within, _call), do: false

  defp side(%{handler: true}), do: :handler

  defp side(%{advice: %{phase: phase}}) when phase in ["before", "around"],
    do: String.to_existing_atom(phase)

  defp side(_advice), do: :after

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

  defp round(to, woven, by_ref) do
    places =
      for {step, all} <- Enum.group_by(woven, & &1.step),
          {%{method: ref, conditional: conditional}, order} <- ordered(all),
          a = by_ref[ref],
          do: {a, step, order, conditional}

    links_to(to, places)
  end

  @doc """
  The links of advice to the method `to`, one for each that runs there:
  round its execution (`nil`) or at a place within it, with its number
  where several run at that place, and whether it is only possible.
  """
  @spec links_to(
          Element.t(),
          [{Advice.t(), Weaving.step() | nil, pos_integer() | nil, boolean()}]
        ) :: [Link.t()]
  def links_to(to, places) do
    nodes = nodes(to)

    places
    |> Enum.group_by(fn {a, _, _, _} -> a.method.id end)
    |> Enum.flat_map(fn {_id, [{a, _, _, _} | _] = places} -> link_to(to, a, places, nodes) end)
  end

  defp link_to(to, advice, places, nodes) do
    # Two aspects may have the same advice of a super class: a sure one counts.
    places = Enum.sort_by(places, fn {_, _, _, possible?} -> possible? end)
    execution = for {_, nil, order, possible?} <- places, do: {advice.phase, order, possible?}

    steps =
      places
      |> Enum.flat_map(&steps(&1, advice.phase, nodes))
      |> Enum.uniq_by(fn {node, {phase, _, _}} -> {node, phase} end)
      |> Enum.sort()

    # What the link says holds for the execution, or for the steps where the
    # advice runs as it is written.
    as_written = for {_, {phase, _, _} = how} <- steps, phase == advice.phase, do: how

    case execution ++ as_written ++ Enum.map(steps, &elem(&1, 1)) do
      [] ->
        []

      [{phase, order, possible?} = how | _] ->
        advice =
          if phase == advice.phase, do: advice, else: %{advice | phase: phase, proceeds: nil}

        steps = Enum.uniq(for {node, there} <- steps, do: step(node, there, how))
        scope = scope(steps, execution != [])
        [link(advice, to.id, order: order, heuristic: possible?, scope: scope)]
    end
  end

  defp scope([], _execution?), do: nil
  defp scope(steps, false), do: %{"nodes" => steps}
  defp scope(steps, true), do: %{"nodes" => steps, "execution" => true}

  # The node of a place, and how the advice runs there.
  defp steps({_, nil, _, _}, _phase, _nodes), do: []

  defp steps({_, %{at: at, front: front?}, order, possible?}, phase, nodes) do
    for {node, at?, shared?} <- List.wrap(nodes[at]) do
      if front? or not at?,
        do: {node, {"before", order, possible? or shared?}},
        else: {node, {phase, order, possible?}}
    end
  end

  # A step, with what differs there from what the link says.
  defp step(node, {phase, order, possible?}, {link_phase, link_order, link_possible?}) do
    differing =
      for {key, there, here} <- [
            {"phase", phase, link_phase},
            {"order", order, link_order},
            {"heuristic", possible?, link_possible?}
          ],
          there != nil and there != here,
          into: %{},
          do: {key, there}

    if differing == %{}, do: node, else: Map.put(differing, "node", node)
  end

  # Where several run, `order` counts them from the outside in.
  defp ordered([only]), do: [{only, nil}]
  defp ordered(all), do: Enum.with_index(all, 1)

  # The node of each instruction that advice is woven round; whether it
  # stands for that instruction or is the first one behind it, and whether
  # the method also reaches it another way than from that instruction, as
  # what follows an empty `catch` block.
  defp nodes(%{attributes: %{"control_flow" => %{"nodes" => nodes} = flow}}) do
    if Enum.any?(nodes, &is_map_key(&1, "woven")) do
      throws = for {%{"kind" => "throw"}, i} <- Enum.with_index(nodes), into: MapSet.new(), do: i
      ways = for %{"from" => i, "to" => to} <- flow["edges"], i not in throws, do: to
      ways = Enum.frequencies(ways)
      own = Map.new(flow["regions"], &{&1["handler"], 0})

      for {%{"woven" => places}, node} <- Enum.with_index(nodes),
          [at, at?] <- places,
          into: %{},
          do: {at, {node, at?, Map.get(ways, node, 0) > Map.get(own, node, 1)}}
    else
      %{}
    end
  end

  defp nodes(_method), do: %{}

  @doc "A method without the places that `SdmapJavaArchive.ControlFlow` notes for `links_to/2`."
  @spec without_places(Element.t()) :: Element.t()
  def without_places(%{attributes: %{"control_flow" => %{"nodes" => nodes} = flow}} = element) do
    if Enum.any?(nodes, &is_map_key(&1, "woven")) do
      flow = %{flow | "nodes" => Enum.map(nodes, &Map.delete(&1, "woven"))}
      %{element | attributes: %{element.attributes | "control_flow" => flow}}
    else
      element
    end
  end

  def without_places(element), do: element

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
