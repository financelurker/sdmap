# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Scans do
  @moduledoc """
  Which classes of its JARs an application makes beans: those in the packages
  that it scans (`@SpringBootApplication`, `@ComponentScan`) and those that an
  `@Import` names. A configuration that it finds so may scan and import further
  ones. Any other class of a bundled JAR only may be a bean, such as what a
  starter configures by itself.
  """

  alias SdmapSdk.Element
  alias SdmapSpring.Java

  @application "org.springframework.boot.autoconfigure.SpringBootApplication"
  @component_scan "org.springframework.context.annotation.ComponentScan"
  @import "org.springframework.context.annotation.Import"

  @typedoc "A class that scans or imports: its name, the packages and the names."
  @type declaration :: %{key: String.t(), packages: [String.t()], imports: [String.t()]}

  @typedoc "The packages, each with a dot at its end, and the classes that are imported."
  @type t :: %{packages: MapSet.t(String.t()), imports: MapSet.t(String.t())}

  @doc "Those of the classes that scan or import."
  @spec declarations(Java.t(), [Element.t()]) :: [declaration()]
  def declarations(java, classes) do
    for class <- classes,
        one = %{
          key: class.key,
          packages: packages(java, class),
          imports: named(java, class, @import, "value")
        },
        one.packages != [] or one.imports != [],
        do: one
  end

  @doc """
  What an application with the declarations `own` finds, by those and by the ones of
  its bundled JARs (`others`) that it finds on the way. Each is taken once.
  """
  @spec reach([declaration()], [declaration()]) :: t()
  def reach(own, others) do
    by_package =
      for(one <- others, package <- packages_of(one.key), do: {package, one})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    by_name = Enum.group_by(others, &outermost(&1.key))
    found = &(Map.get(by_package, &1, []) ++ Map.get(by_name, &1, []))
    spread(own, found, %{packages: MapSet.new(), imports: MapSet.new()})
  end

  defp spread([], _found, reach), do: reach

  defp spread([one | rest], found, reach) do
    packages = Enum.reject(one.packages, &(&1 in reach.packages))
    imports = Enum.reject(one.imports, &(&1 in reach.imports))

    reach = %{
      packages: Enum.into(packages, reach.packages),
      imports: Enum.into(imports, reach.imports)
    }

    (packages ++ imports) |> Enum.flat_map(found) |> Kernel.++(rest) |> spread(found, reach)
  end

  @doc "Whether the application finds the class with the name, or the class around it."
  @spec there?(t(), String.t()) :: boolean()
  def there?(reach, name) do
    name in reach.imports or outermost(name) in reach.imports or
      Enum.any?(packages_of(name), &(&1 in reach.packages))
  end

  defp outermost(name), do: name |> String.split("$", parts: 2) |> hd()

  # The packages that a class is in, from the outermost, each with a dot at its end.
  defp packages_of(name) do
    name |> String.split(".") |> Enum.drop(-1) |> Enum.scan("", &(&2 <> &1 <> "."))
  end

  defp packages(java, class) do
    for {type, names, classes} <- [
          {@application, ~w(scanBasePackages), "scanBasePackageClasses"},
          {@component_scan, ~w(basePackages value), "basePackageClasses"}
        ],
        a <- Java.find(java, Java.annotations(class), type),
        package <- packages(a, names, named(java, class, type, classes), class),
        do: package
  end

  defp packages(annotation, names, classes, class) do
    named = for name <- names, value <- Java.values(annotation, name), is_binary(value), do: value

    case named ++ Enum.map(classes, &package/1) do
      [] -> [package(class.key) <> "."]
      found -> Enum.map(found, &(&1 <> "."))
    end
  end

  defp package(name), do: name |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")

  defp named(java, class, type, name) do
    for a <- Java.find(java, Java.annotations(class), type),
        %{"class" => value} <- Java.values(a, name),
        do: value
  end
end
