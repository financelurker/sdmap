# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.HandledErrors do
  @moduledoc """
  Which `@ExceptionHandler` method surely gets the exception of a controller
  method that always ends with the same one:

      @GetMapping("/old")
      String old() { throw new GoneException(); }

  Spring asks the controller first, then each advice by its `@Order`; of the
  handlers of the first class that has one for the exception, it takes the one
  that names the nearest class. The method gets `errors` with `handled_by`.

  The map does not tell where the method has parameters (to read them may fail
  before it runs), where two advice classes with a handler have the same
  order, where one of them may not be there, where a super class is not
  known, or where a `HandlerExceptionResolver` comes before the handlers: it may
  leave the exception to them.

  For each method of a controller with handlers, it also says which of
  their exceptions only the code that it leads to may cause (`errors_from`, see
  `SdmapSpring.FrameworkErrors`); SDMap follows that once it has the whole map.
  """

  alias SdmapJavaArchive.Exceptions
  alias SdmapReach.Returns
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.{Element, Enrichment, Link}
  alias SdmapSpring.{FrameworkErrors, Java, WebCallbacks}

  # The order of an advice without one.
  @last 2_147_483_647

  @doc "The methods with what is known of the exceptions that the handlers among the `links` get."
  @spec enrichments(Java.t(), [Element.t()], [Link.t()]) :: [Enrichment.t()]
  def enrichments(java, classes, links) do
    handlers = links |> Enum.filter(&Index.error_handler?/1) |> Enum.group_by(& &1.to)

    for class <- classes,
        links = handlers[class.id],
        links != nil,
        named = links |> Enum.flat_map(&Index.handled/1) |> Enum.uniq(),
        method <- Java.methods(java, class),
        attributes =
          "errors_from"
          |> said(FrameworkErrors.sort(named, java, method))
          |> Map.merge(said("errors", sure(java, links, class, method))),
        attributes != %{} do
      Enrichment.new(method.id, attributes: attributes)
    end
  end

  defp said(_name, said) when said == %{}, do: %{}
  defp said(name, said), do: %{name => said}

  # The key of the handler that surely gets the exception of the method.
  defp sure(java, links, class, method) do
    with true <- method.attributes["parameters"] in [nil, []],
         thrown when thrown != nil <- Returns.only_throws(method) do
      lineage =
        Exceptions.lineage(thrown, &(java.types[&1] && java.types[&1].attributes["super"]))

      case handler(links, class, lineage, java) do
        nil -> %{}
        handler -> %{"handled_by" => handler}
      end
    else
      _ -> %{}
    end
  end

  # The links that name the class or one above it, by whose they are: of the
  # first, the one that names the nearest. Spring's own resolvers, which run the
  # handlers, have the order 0.
  defp handler(links, class, lineage, java) do
    {resolvers, links} = Enum.split_with(links, &resolver?(java, &1))

    if not Enum.any?(resolvers, &((&1.attributes["order"] || @last) < 0)),
      do: first_handler(links, class, lineage, java)
  end

  defp resolver?(java, link),
    do: Java.method_name(java.all[link.from]) in WebCallbacks.resolving()

  defp first_handler(links, class, lineage, java) do
    matching =
      for l <- links,
          method = java.all[l.from],
          near = Enum.find_index(lineage, &(&1 in Index.handled(l))),
          near != nil,
          do: {place(l, method, class), near, method, l}

    with "java.lang.Throwable" <- List.last(lineage),
         [_ | _] <- matching,
         {place, _, _, _} = Enum.min_by(matching, &elem(&1, 0)),
         first = Enum.filter(matching, &(elem(&1, 0) == place)),
         false <- Enum.any?(first, fn {_, _, _, l} -> l.attributes["heuristic"] end),
         [_] <- Enum.uniq_by(first, fn {_, _, method, _} -> method.parent end),
         {_, nearest, _, _} = Enum.min_by(first, &elem(&1, 1)),
         [{_, _, method, _}] <- Enum.filter(first, &(elem(&1, 1) == nearest)) do
      method.key
    else
      _ -> nil
    end
  end

  defp place(_link, %{parent: parent}, %{id: parent}), do: {0, 0}
  defp place(link, _method, _class), do: {1, link.attributes["order"] || @last}
end
