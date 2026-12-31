# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.WebParts do
  @moduledoc """
  The classes that `SdmapSpring.WebAspects` looks for, such as filters and
  controller advice, by the application that they run in: an application and the
  JARs that it bundles have them in common, so an advice in a library is for the
  controllers of the application, and one of the application for those in the
  library.

  In another JAR than the endpoint, a class is surely there only

    * if each application that bundles the endpoint has it, and
    * if it is a bean of the application without a condition: the application finds
      it or the class whose `@Bean` method makes it (`SdmapSpring.Scans`).

  Any other one only may be there.

  This is for the JARs that several applications bundle. One that only one of them
  bundles is analyzed as a part of that application.
  """

  alias SdmapJavaFlow.Conditions
  alias SdmapSdk.Element
  alias SdmapSpring.{Beans, Java, Scans, WebAspects}

  @typedoc "By application and by source in it: the classes, each with whether it is surely there."
  @type t :: %{String.t() => %{String.t() => [{Element.t(), boolean()}]}}

  @doc """
  The classes of each application. `applications` are those that bundle a source
  (`SdmapSpringConfig.Values.applications/4`), and `java` gives the code of a source.
  """
  @spec index(%{String.t() => [{String.t(), term()}]}, (String.t() -> Java.t())) :: t()
  def index(applications, java) do
    pairs = for {source, hosts} <- applications, {host, _} <- hosts, do: {host, source}
    sources = pairs |> Enum.flat_map(&Tuple.to_list/1) |> Enum.uniq()
    parts = Map.new(sources, &{&1, parts(java.(&1))})

    pairs
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {host, bundled} -> {host, application(host, bundled, parts)} end)
  end

  @doc """
  The classes that others than `source` have for its endpoints, sorted by name, and
  the names of those that may not be there.
  """
  @spec of_others(t(), String.t(), [String.t()]) :: {[Element.t()], MapSet.t(String.t())}
  def of_others(index, source, applications) do
    applications = if is_map_key(index, source), do: [source | applications], else: applications

    found =
      for(
        application <- applications,
        {other, classes} <- index[application],
        other != source,
        {class, sure?} <- classes,
        do: {class, sure?}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort_by(fn {class, _} -> {class.key, class.source} end)

    unsure =
      for {class, sure} <- found,
          length(sure) < length(applications) or false in sure,
          into: MapSet.new(),
          do: class.key

    {Enum.map(found, &elem(&1, 0)), unsure}
  end

  # What a source has: its classes of interest with whether something else than a
  # scan has to make each a bean, and what it says about scans and imports.
  defp parts(java) do
    classes = Java.classes(java)
    parts = Enum.filter(classes, &WebAspects.part?(java, &1))

    makers =
      for class <- parts,
          method <- Java.methods(java, class),
          Beans.bean_method?(java, method),
          Conditions.of_bean(java, class, method) == [],
          do: {method.attributes["returns"], class.key}

    %{
      classes:
        for(c <- parts, do: {c, Beans.stereotypes(java, c) != [], Conditions.of(java, c) == []}),
      makers: Enum.group_by(makers, &elem(&1, 0), &elem(&1, 1)),
      declarations: Scans.declarations(java, classes)
    }
  end

  defp application(host, bundled, parts) do
    all = for source <- [host | bundled], do: parts[source]

    reach =
      Scans.reach(parts[host].declarations, Enum.flat_map(bundled, &parts[&1].declarations))

    makers =
      all |> Enum.map(& &1.makers) |> Enum.reduce(&Map.merge(&1, &2, fn _, a, b -> a ++ b end))

    there? = &Scans.there?(reach, &1)

    Map.new([host | bundled], fn source ->
      {source,
       for {class, declared?, always?} <- parts[source].classes do
         sure? =
           (declared? and always? and there?.(class.key)) or
             Enum.any?(makers[class.key] || [], there?)

         {class, sure?}
       end}
    end)
  end
end
