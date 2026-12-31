# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.LoadTime do
  @moduledoc """
  The aspects that AspectJ weaves into the classes of an artifact while
  they load, as its `META-INF/aop.xml` names them: `intercepts` links with
  `mechanism: weaving`, as for those that the compiler wove
  (`SdmapJar.Woven`). `SdmapAspectJ.LoadTime` reads the file and finds the
  methods, and the places within them.

  Weaving is on only if the application is started with AspectJ's agent
  (`-javaagent`), which the artifact does not tell. So the links are
  heuristic, unless the application switches weaving on itself with
  `@EnableLoadTimeWeaving`.

  Warnings: `aspect_load_time` once for the artifact, where the aspects are
  only possible; `aspect_not_linked` for advice at places that are no step
  of a method (`staticinitialization`, `lock`), for an aspect whose class
  the artifact does not hold, and for what is not read; `unresolved_pointcut` for a
  pointcut that cannot be read or resolved.
  """

  alias SdmapAspectJ.{LoadTime, Pointcut}
  alias SdmapJar.Woven
  alias SdmapJavaFlow.Classes
  alias SdmapSdk.{Diagnostic, Element, Link}

  @switch "org.springframework.context.annotation.EnableLoadTimeWeaving"

  @doc """
  The links and warnings for the `files` (path and content), and the
  elements with the steps at which the advice goes on to the method;
  `read` gives the bytes of a class, and the `classes` have the places
  within their methods.
  """
  @spec links(
          [Element.t()],
          [{String.t(), binary()}],
          (Element.t() -> {:ok, binary()} | term()),
          [SdmapJavaArchive.ClassFile.t()],
          map()
        ) :: {[Element.t()], [Link.t()], [Diagnostic.t()]}
  def links(elements, [], _read, _classes, _loc), do: {elements, [], []}

  def links(elements, files, read, classes, loc) do
    config = LoadTime.read(files)
    result = LoadTime.select(config, elements, read, places(classes))
    on? = Enum.any?(elements, &switch?/1)
    {advices, elements} = Woven.proceeding(elements, Enum.map(result.selected, & &1.advice))

    links =
      for {%{methods: methods, steps: steps}, advice} <- Enum.zip(result.selected, advices),
          {method, step, sure?} <- for({m, sure?} <- methods, do: {m, nil, sure?}) ++ steps do
        {method, {advice, step, nil, not (on? and sure?)}}
      end
      |> Enum.group_by(&elem(&1, 0).id)
      |> Enum.sort()
      |> Enum.flat_map(fn {_id, [{method, _} | _] = places} ->
        Woven.links_to(method, Enum.map(places, &elem(&1, 1)))
      end)

    warn = &Diagnostic.warning(&1, &2, Map.merge(loc, &3))
    {elements, links, possible(result, files, on?, warn) ++ warnings(config, result, warn)}
  end

  defp places(classes) do
    places =
      for class <- classes,
          %{join_points: [_ | _] = places} = m <- class.methods,
          into: %{},
          do: {class.name <> "#" <> m.name <> m.descriptor, places}

    &Map.get(places, &1.key, [])
  end

  defp switch?(%Element{type: "unit"} = class) do
    Enum.any?(
      Classes.annotations(class),
      &(&1["type"] == @switch and
          not Enum.any?(Classes.values(&1, "aspectjWeaving"), fn v ->
            match?(%{"constant" => "DISABLED"}, v)
          end))
    )
  end

  defp switch?(_element), do: false

  defp possible(%{aspects: []}, _files, _on?, _warn), do: []
  defp possible(_result, _files, true, _warn), do: []

  defp possible(%{aspects: aspects}, [{path, _} | _], false, warn) do
    [
      warn.(
        :aspect_load_time,
        "#{path} names #{length(aspects)} #{if(match?([_], aspects), do: "aspect", else: "aspects")} " <>
          "that AspectJ weaves while classes load, if the application is started with its " <>
          "agent (-javaagent); they are linked as possible",
        %{}
      )
    ]
  end

  defp warnings(config, result, warn) do
    unread = for text <- config.unread, do: "#{text} is not read"

    unknown =
      for name <- result.unknown,
          do:
            "#{name}: the aspect is not among the classes of the artifact; its advice is not linked"

    without =
      for %{advice: a} <- result.selected,
          text = without_step(Pointcut.without_step(a.pointcut)),
          do: {"#{name(a)} has the pointcut #{inspect(a.expression)}, which #{text}", a}

    failed = for {a, reason} <- result.failed, do: {pointcut(a, "does not parse: #{reason}"), a}

    open =
      for %{advice: a, reasons: reasons} <- result.selected,
          reason <- reasons,
          do: {pointcut(a, reason), a}

    Enum.map(unread ++ unknown, &warn.(:aspect_not_linked, &1, %{})) ++
      at(:aspect_not_linked, without, warn) ++ at(:unresolved_pointcut, failed ++ open, warn)
  end

  defp without_step(:none), do: nil

  defp without_step(:only),
    do:
      "selects places that are no step of a method, such as the initialization of a class; " <>
        "its advice is not linked"

  defp without_step(:also),
    do:
      "also selects places that are no step of a method, such as the initialization of a " <>
        "class; its advice is linked only at the others"

  defp at(code, messages, warn),
    do:
      for(
        {text, a} <- Enum.uniq(messages),
        do: warn.(code, text, %{"element" => a.method.parent, "source" => a.method.source})
      )

  defp pointcut(advice, reason) do
    "#{name(advice)} has the pointcut #{inspect(advice.expression)}, which cannot be resolved (#{reason})"
  end

  defp name(advice), do: "#{advice.aspect.key}: #{Classes.method_name(advice.method)}"
end
