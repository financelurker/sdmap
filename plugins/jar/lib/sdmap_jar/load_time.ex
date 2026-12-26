# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.LoadTime do
  @moduledoc """
  The aspects that AspectJ weaves into the classes of an artifact while
  they load, as its `META-INF/aop.xml` names them: `intercepts` links with
  `mechanism: weaving`, as for those that the compiler wove
  (`SdmapJar.Woven`). `SdmapAspectJ.LoadTime` reads the file and finds the
  methods.

  Weaving is on only if the application is started with AspectJ's agent
  (`-javaagent`), which the artifact does not tell. So the links are
  heuristic, unless the application switches weaving on itself with
  `@EnableLoadTimeWeaving`.

  Warnings: `aspect_load_time` once for the artifact, where the aspects are
  only possible; `aspect_not_linked` for advice at places within methods
  (`call`, `get`, `set`, `handler`), for an aspect whose class the artifact
  does not hold, and for what is not read; `unresolved_pointcut` for a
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
  `read` gives the bytes of a class.
  """
  @spec links(
          [Element.t()],
          [{String.t(), binary()}],
          (Element.t() -> {:ok, binary()} | term()),
          map()
        ) :: {[Element.t()], [Link.t()], [Diagnostic.t()]}
  def links(elements, [], _read, _loc), do: {elements, [], []}

  def links(elements, files, read, loc) do
    config = LoadTime.read(files)
    result = LoadTime.select(config, elements, read)
    on? = Enum.any?(elements, &switch?/1)
    {advices, elements} = Woven.proceeding(elements, Enum.map(result.selected, & &1.advice))

    links =
      for {%{methods: methods}, advice} <- Enum.zip(result.selected, advices),
          {method, sure?} <- methods,
          do: Woven.link(advice, method.id, heuristic: not (on? and sure?))

    # Two aspects may have the same advice of a super class.
    links =
      links
      |> Enum.sort_by(&{&1.attributes["heuristic"] == true, Link.sort_key(&1)})
      |> Enum.uniq_by(&Link.sort_key/1)

    warn = &Diagnostic.warning(&1, &2, Map.merge(loc, &3))
    {elements, links, possible(result, files, on?, warn) ++ warnings(config, result, warn)}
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

    within =
      for %{advice: a} <- result.selected,
          text = within(Pointcut.selects(a.pointcut)),
          do: {"#{name(a)} has the pointcut #{inspect(a.expression)}, which #{text}", a}

    failed = for {a, reason} <- result.failed, do: {pointcut(a, "does not parse: #{reason}"), a}

    open =
      for %{advice: a, reasons: reasons} <- result.selected,
          reason <- reasons,
          do: {pointcut(a, reason), a}

    Enum.map(unread ++ unknown, &warn.(:aspect_not_linked, &1, %{})) ++
      at(:aspect_not_linked, within, warn) ++ at(:unresolved_pointcut, failed ++ open, warn)
  end

  defp within(:execution), do: nil

  defp within(:within),
    do: "selects places within methods, such as a call or a field; its advice is not linked"

  defp within(:any) do
    "also selects places within methods, such as a call; its advice is linked only where it " <>
      "runs round a method"
  end

  defp at(code, messages, warn),
    do:
      for(
        {text, a} <- Enum.uniq(messages),
        do: warn.(code, text, %{"element" => a.method.parent})
      )

  defp pointcut(advice, reason) do
    "#{name(advice)} has the pointcut #{inspect(advice.expression)}, which cannot be resolved (#{reason})"
  end

  defp name(advice), do: "#{advice.aspect.key}: #{Classes.method_name(advice.method)}"
end
