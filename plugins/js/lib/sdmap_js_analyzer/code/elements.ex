# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJsAnalyzer.Code.Elements do
  @moduledoc """
  The elements and links of the code of a project, as the specification's
  "Attributes of JavaScript and TypeScript elements" defines them: a
  `namespace` for each folder, a `unit` for each file and for each class,
  interface, enum, type and namespace in it, a `function` for each function
  and method, and what `references` what.
  """

  alias SdmapJsAnalyzer.Code.Project
  alias SdmapSdk.{Element, Link}

  @root "(project folder)"

  @typedoc "The source of a file, and the artifact that holds it."
  @type home :: {source :: String.t(), artifact :: String.t()}

  @doc "The elements of all files. `home` says where a file belongs to."
  @spec elements(Project.t(), (String.t() -> home())) :: [Element.t()]
  def elements(project, home) do
    files = Enum.sort(project.files)

    folders =
      for {path, _} <- files, reduce: %{} do
        folders ->
          language = Project.language(path)
          key = {home.(path), folder(path)}
          Map.update(folders, key, [language], &[language | &1])
      end

    for {{{source, artifact}, folder}, languages} <- Enum.sort(folders) do
      Element.new("namespace", source, folder, parent: artifact, layers: languages)
    end ++ Enum.flat_map(files, fn {path, file} -> file(path, file, home.(path), project) end)
  end

  defp folder(path) do
    case Path.dirname(path) do
      "." -> @root
      folder -> folder
    end
  end

  defp file(path, file, {source, _}, project) do
    namespace = Element.new("namespace", source, folder(path)).id
    base = %{source: source, layers: [Project.language(path)], types: names(path, file, project)}

    case file.outline do
      nil ->
        {code, _line} = file.invalid

        [
          unit(
            path,
            Path.basename(path),
            namespace,
            %{"kind" => "module", "unread" => code},
            base
          )
        ]

      outline ->
        attributes = %{"kind" => "module", "fields" => fields(outline.fields, base)}
        module = unit(path, Path.basename(path), namespace, attributes, base)
        inner = Enum.flat_map(outline.units, &declared(&1, path, module.id, base))
        [module | functions(outline.functions, module, base)] ++ inner
    end
  end

  defp declared(unit, path, module, base) do
    {name, outer} = unit.name |> String.split(".") |> List.pop_at(-1)

    parent =
      if outer == [],
        do: module,
        else: Element.new("unit", base.source, key(path, Enum.join(outer, "."))).id

    attributes = %{
      "kind" => Atom.to_string(unit.kind),
      "access" => unit.access,
      "super" => unit.super && typed(unit.super, base),
      "interfaces" => Enum.map(unit.interfaces, &typed(&1, base)),
      "type_parameters" => unit.type_parameters,
      "type" => typed(unit.type, base),
      "annotations" => annotations(unit.annotations, base),
      "fields" => fields(unit.fields, base),
      "line" => unit.line
    }

    element = unit(key(path, unit.name), name, parent, attributes, base)
    [element | functions(unit.functions, element, base)]
  end

  defp unit(key, name, parent, attributes, base) do
    Element.new("unit", base.source, key,
      name: name,
      parent: parent,
      layers: base.layers,
      attributes: present(attributes)
    )
  end

  @doc "The key of what a file declares under a name."
  @spec key(String.t(), String.t()) :: String.t()
  def key(path, name), do: path <> "::" <> name

  defp fields(fields, base) do
    for f <- fields do
      present(%{
        "name" => f.name,
        "type" => typed(f.type, base),
        "access" => f.access,
        "annotations" => annotations(f.annotations, base)
      })
    end
  end

  defp functions(functions, unit, base) do
    for f <- functions do
      name = f.name <> if(f.form, do: "(#{f.form})", else: "")
      annotations = Enum.map(f.parameters, &annotations(&1.annotations, base))

      attributes = %{
        "kind" => Atom.to_string(f.kind),
        "access" => f.access,
        "parameters" => Enum.map(f.parameters, &(typed(&1.type, base) || "?")),
        "parameter_names" => names(f.parameters),
        "parameter_annotations" => if(Enum.any?(annotations, &(&1 != [])), do: annotations),
        "returns" => typed(f.returns, base),
        "annotations" => annotations(f.annotations, base),
        "line" => f.line
      }

      Element.new("function", base.source, unit.key <> "#" <> name,
        name: f.name,
        parent: unit.id,
        layers: base.layers,
        attributes: present(attributes)
      )
    end
  end

  # A parameter that is taken apart, `({a, b})`, has no name.
  defp names(parameters) do
    names = Enum.map(parameters, & &1.name)
    if Enum.all?(names, &is_binary/1), do: names
  end

  defp annotations(list, base) do
    for %{name: name, arguments: arguments} <- list do
      %{"type" => typed(name, base), "values" => values(arguments || [])}
    end
  end

  # An object alone has names for its values, others have their place.
  defp values([%{} = object]), do: json(object)

  defp values(arguments),
    do: for({value, i} <- Enum.with_index(arguments), into: %{}, do: {"#{i}", json(value)})

  defp json({:code, text}), do: %{"code" => text}
  defp json(list) when is_list(list), do: Enum.map(list, &json/1)
  defp json(%{} = map), do: Map.new(map, fn {key, value} -> {key, json(value)} end)

  defp json(integer) when is_integer(integer) and abs(integer) > 9_007_199_254_740_991,
    do: Integer.to_string(integer)

  defp json(value), do: value

  defp present(map), do: Map.reject(map, fn {_, value} -> value in [nil, [], %{}] end)

  ## Types

  # A name, with what is before it: part of a string or of another name, and
  # what is after it: the name of a member.
  @name ~r/"[^"]*"|'[^']*'|(?<![\w$.])[\p{L}_$][\p{L}\p{N}_$]*(?:\.[\p{L}_$][\p{L}\p{N}_$]*)*(?!\??:|[\w$])/u

  # A type as written, each name of the project or of a package with where it is from.
  defp typed(nil, _base), do: nil

  defp typed(text, %{types: types}) when types == %{}, do: text

  defp typed(text, %{types: types}) do
    Regex.replace(@name, text, fn name ->
      [first | rest] = String.split(name, ".")

      case types[name] || types[first] do
        nil -> name
        {:star, prefix} when rest != [] -> key(prefix, Enum.join(rest, "."))
        {:star, _} -> name
        full when is_map_key(types, name) -> full
        full -> Enum.join([full | rest], ".")
      end
    end)
  end

  # What the names of a file stand for: {:star, file} for `import * as name`.
  defp names(path, file, project) do
    taken =
      for %{how: :import} = import <- file.module.imports,
          {there, here} <- import.names,
          to = Project.from(project, file.targets[import.source], there),
          full = full(to, project),
          into: %{},
          do: {here, full}

    own = if file.outline, do: file.outline.units, else: []
    for unit <- own, into: taken, do: {unit.name, key(path, unit.name)}
  end

  defp full({:package, package, "*"}, _project), do: {:star, package(package)}
  defp full({:file, path, "*"}, _project), do: {:star, path}
  defp full({:package, package, name}, _project), do: key(package(package), name)
  defp full({:file, path, name}, _project), do: key(path, name)
  defp full(nil, _project), do: nil

  # A package is told apart from a folder of its name.
  defp package(name), do: "npm/" <> name

  ## References

  @doc """
  What each unit uses of other units. What is only used as a type leaves
  nothing in the code that runs (`type_only`). A file loads another one
  `lazy` or in a `worker` where no other code of it loads that one at once.
  """
  @spec references(Project.t(), (String.t() -> home())) :: [Link.t()]
  def references(project, home) do
    units = Map.new(project.files, fn {path, file} -> {path, top(file)} end)
    id = fn path, key -> Element.new("unit", path |> home.() |> elem(0), key).id end

    project.files
    |> Enum.flat_map(fn {path, file} -> uses(path, file, project, units) end)
    |> Enum.reject(fn {{_, from}, {_, to}, _} -> from == to end)
    |> Enum.group_by(fn {from, to, _} -> {from, to} end, &elem(&1, 2))
    |> Enum.map(fn {{{from_path, from}, {to_path, to}}, hows} ->
      Link.new("references", id.(from_path, from), id.(to_path, to), how(hows))
    end)
    |> Enum.sort_by(&{&1.from, &1.to})
  end

  # The names that a file declares at its top level: its units, and its
  # functions and values, which belong to the unit of the file.
  defp top(%{outline: nil}), do: %{units: MapSet.new(), values: MapSet.new()}

  defp top(%{outline: outline}) do
    %{
      units: MapSet.new(outline.units, & &1.name),
      values: MapSet.new(outline.functions ++ outline.fields, & &1.name)
    }
  end

  # It is there at once if anything needs it at once.
  defp how(hows) do
    hows = Enum.uniq(hows)

    cond do
      :code in hows -> %{}
      :lazy in hows -> %{"loads" => "lazy"}
      :worker in hows -> %{"loads" => "worker"}
      true -> %{"type_only" => true}
    end
  end

  defp uses(_path, %{outline: nil}, _project, _units), do: []

  defp uses(path, file, project, units) do
    imported =
      for %{how: :import} = import <- file.module.imports,
          {there, here} <- import.names,
          into: %{},
          do: {here, {target(file, import.source, there, project, units), import.type}}

    module = {path, path}
    parts = [{module, [], file.outline} | Enum.map(file.outline.units, &of_unit(&1, path))]

    named =
      for {from, around, part} <- parts,
          {how, names} <- [code: part.uses, type: part.types],
          name <- names,
          to = named(name, around, imported, path, units),
          {to, type?} = to,
          to != nil,
          do: {from, to, if(type?, do: :type, else: how)}

    given = given(file)
    used = for {_, _, part} <- parts, n <- part.uses ++ part.types, into: MapSet.new(), do: n

    handed_on =
      for {{source, there}, type?} <- given,
          to = target(file, source, there, project, units),
          do: {module, to, if(type?, do: :type, else: :code)}

    whole =
      for import <- file.module.imports,
          how = whole(import, used, given, file.keeps or Project.language(path) != "typescript"),
          {:file, to} when is_map_key(units, to) <- [file.targets[import.source]],
          do: {module, {to, to}, how}

    named ++ handed_on ++ whole
  end

  # What the file takes of others only to export it, and whether that is a type.
  defp given(%{module: module}) do
    types =
      for %{names: names, source: source, type: true} <- module.imports,
          {there, _} <- names,
          into: MapSet.new(),
          do: {source, there}

    for {_, {:from, source, there}} <- module.exports,
        into: %{},
        do: {{source, there}, {source, there} in types}
  end

  defp of_unit(unit, path),
    do: {{path, key(path, unit.name)}, unit.name |> String.split(".") |> prefixes(), unit}

  # The names of the namespaces around a unit and its own, the inner one first.
  defp prefixes(names), do: names |> Enum.scan(&(&2 <> "." <> &1)) |> Enum.reverse()

  defp named(name, around, imported, path, units) do
    case imported do
      %{^name => found} ->
        found

      _ ->
        names = Enum.map(around, &(&1 <> "." <> name)) ++ [name]

        cond do
          own = Enum.find(names, &(&1 in units[path].units)) -> {{path, key(path, own)}, false}
          name in units[path].values -> {{path, path}, false}
          true -> nil
        end
    end
  end

  # The unit of what a name of another file stands for. If its declaration is
  # not found, such as in a file that could not be read, it is that file.
  defp target(file, source, name, project, units) do
    case {Project.from(project, file.targets[source], name), file.targets[source]} do
      {{:file, path, name}, _} when is_map_key(units, path) ->
        if name in units[path].units, do: {path, key(path, name)}, else: {path, path}

      {nil, {:file, path}} when is_map_key(units, path) ->
        {path, path}

      _ ->
        nil
    end
  end

  # How a file needs the whole of another one, `nil` if it takes names of it.
  # What it imports and does not use, TypeScript leaves out.
  defp whole(%{how: :lazy}, _used, _given, _keeps), do: :lazy
  defp whole(%{how: :worker}, _used, _given, _keeps), do: :worker
  defp whole(%{how: :type}, _used, _given, _keeps), do: :type
  defp whole(%{how: :export, names: [_ | _]}, _used, _given, _keeps), do: nil

  defp whole(%{how: :import, names: [_ | _] = names} = import, used, given, keeps?) do
    cond do
      Enum.any?(names, fn {there, here} ->
        here in used or is_map_key(given, {import.source, there})
      end) ->
        nil

      import.type or not keeps? ->
        :type

      true ->
        :code
    end
  end

  defp whole(import, _used, _given, _keeps), do: if(import.type, do: :type, else: :code)
end
