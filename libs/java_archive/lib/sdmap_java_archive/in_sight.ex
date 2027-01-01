# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.InSight do
  @moduledoc """
  The public methods of an application that only its own code can call, so that what their
  parameters get is what the calls in sight pass.

  Code that is not in sight may call a method:

    * of a class with a super type of a library, which may declare the method, or with a class
      below it that has one;
    * with an annotation, also of a parameter, as a framework reads these, and the constructor
      of a class with one;
    * that sets a property (`setListener`), which a framework calls by its name;
    * whose name reflection looks up, and any method if the code looks one up by a name that it
      computes, or all of them.

  A call counts for each method that it may run: with the same name and descriptor in the
  class that it names, or in one above or below it. Nothing is known of the methods of a type
  where more than a few classes have one.
  """

  @object "java.lang.Object"
  @looks_up ~r/^java\.lang\.(Class#get(Declared)?Methods?\(|invoke\.MethodHandles\$Lookup#find(Virtual|Special|Static)\()/
  @max_run 16

  @typedoc """
  The keys of these methods, which methods with code a call of each key may run at and below
  the class that it names, and the types right above each class.
  """
  @type t :: %{
          methods: MapSet.t(String.t()),
          run: %{String.t() => [String.t()]},
          above: %{String.t() => [String.t()]}
        }

  @doc "These methods of a complete application with all its classes."
  @spec read([map()]) :: t()
  def read(classes) do
    looked_up = looked_up(classes)
    above = Map.new(classes, &{&1.name, [&1.super | &1.interfaces] -- [nil, @object]})

    ups = if :any in looked_up, do: [], else: Enum.map(classes, &{&1, ups(&1.name, above)})
    # A library may call what such a class inherits, too.
    inherited =
      for {c, nil} <- ups, up <- seen_above([c.name], above, []), into: MapSet.new(), do: up

    run =
      for {c, [_ | _] = ups} <- ups,
          c.name not in inherited,
          m <- c.methods,
          not (m.name == "<init>" and c.annotations != []),
          m.access -- ~w(abstract native) == m.access and m.descriptor =~ ~r/^\([^)]*L/,
          up <- ups do
        {"#{up}##{m.name}#{m.descriptor}",
         {"#{c.name}##{m.name}#{m.descriptor}", open?(m, looked_up)}}
      end
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    open =
      for {_key, methods} <- run,
          {method, open?} <- methods,
          open? or match?([_ | _], Enum.drop(methods, @max_run)),
          into: MapSet.new(),
          do: method

    run =
      Map.new(run, fn {key, methods} -> {key, for({m, _} <- methods, m not in open, do: m)} end)

    %{methods: run |> Map.values() |> Enum.concat() |> MapSet.new(), run: run, above: above}
  end

  @doc "No method."
  @spec none() :: t()
  def none, do: %{methods: MapSet.new(), run: %{}, above: %{}}

  @doc "The methods among these that a call of the method `key` may run."
  @spec run(t(), String.t()) :: [String.t()]
  def run(%{run: run}, _key) when run == %{}, do: []

  def run(%{run: run, above: above}, key) do
    with [class, signature] <- String.split(key, "#", parts: 2),
         ups when ups != nil <- ups(class, above) do
      ups |> Enum.flat_map(&Map.get(run, "#{&1}##{signature}", [])) |> Enum.uniq()
    else
      _ -> []
    end
  end

  defp open?(
         %{annotations: annotations, parameter_annotations: parameters, name: name},
         looked_up
       ) do
    annotations != [] or Enum.any?(parameters, &(&1 != [])) or name =~ ~r/^set[A-Z]/ or
      name in looked_up
  end

  # The class and all types above it; nil if one of them is not in sight.
  defp ups(class, above) do
    seen = seen_above([class], above, [])

    if Enum.all?(seen, fn up -> Enum.all?(above[up], &is_map_key(above, &1)) end) and seen != [],
      do: seen
  end

  # The types above classes that are in sight, with these.
  defp seen_above([], _above, seen), do: seen

  defp seen_above([class | rest], above, seen) do
    if class in seen or not is_map_key(above, class),
      do: seen_above(rest, above, seen),
      else: seen_above(above[class] ++ rest, above, [class | seen])
  end

  # The names that reflection looks methods up by.
  defp looked_up(classes) do
    for c <- classes,
        %{control_flow: %{"nodes" => nodes}} <- c.methods,
        %{"method" => key} = node <- nodes,
        is_binary(key) and key =~ @looks_up,
        into: MapSet.new() do
      case Enum.find(node["from"] || [], &is_map_key(&1 || %{}, "constant")) do
        %{"constant" => "\"" <> name} -> String.trim_trailing(name, "\"")
        _ -> :any
      end
    end
  end
end
