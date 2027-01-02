# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNpm.Projects do
  @moduledoc """
  Which applications and libraries a project folder builds, and how: from
  `angular.json`, from the `project.json` files of Nx (or `workspace.json`
  of its older versions), and from the `package.json` of each workspace.

  A folder without any of them is one project, the one of its
  `package.json`. An application that nothing builds, such as one that only
  runs end-to-end tests, is left out.
  """

  import SdmapJs.Json, only: [map: 1, text: 1]

  alias SdmapJs.Json

  @typedoc """
  An application or library:

    * `name`: its name, unique in the folder
    * `kind`: `application` or `library`
    * `root`: its folder, `""` for the root
    * `source_root`: the folder of its code
    * `package`: its `package.json`, or the nearest one above
    * `defined_in`: the file that says how it is built
    * `configuration`: the configuration of the build that holds, if any
    * `main`, `index`, `tsconfig`: the files where the build starts
    * `replaced`: the files that the build takes instead of others
  """
  @type project :: %{
          name: String.t(),
          kind: String.t(),
          root: String.t(),
          source_root: String.t(),
          package: String.t() | nil,
          defined_in: String.t() | nil,
          configuration: String.t() | nil,
          main: [String.t()],
          index: String.t() | nil,
          tsconfig: String.t() | nil,
          replaced: %{String.t() => String.t()}
        }

  @typedoc "Reads a file of the folder by its path."
  @type read :: (String.t() -> {:ok, binary()} | {:error, term()})

  @typedoc "A problem: its code, the file or project, and more."
  @type problem ::
          {:invalid, String.t()}
          | {:not_built, String.t()}
          | {:unknown_configuration, String.t(), String.t()}

  @doc """
  The projects, sorted by name. `paths` are the files of the folder, and
  `configuration` is the one asked for, or `nil` for what a build takes
  by itself.
  """
  @spec find([String.t()], read(), String.t() | nil) :: {[project()], [problem()]}
  def find(paths, read, configuration) do
    {objects, invalid} = objects(paths, read)

    packages =
      for {path, object} <- objects, Path.basename(path) == "package.json", do: {path, object}

    context = %{objects: objects, packages: Map.new(packages), asked: configuration}

    {defined, problems} =
      objects |> Enum.flat_map(&defined/1) |> Enum.map(&project(&1, context)) |> Enum.unzip()

    defined = Enum.reject(defined, &is_nil/1)
    roots = MapSet.new(defined, & &1.root)

    others =
      for {path, object} <- packages,
          root = folder(path),
          root not in roots,
          root != "" or (defined == [] and length(packages) == 1) or starts?(object),
          do: package_project(path, root, object)

    {named(defined ++ others), invalid ++ Enum.concat(problems)}
  end

  # The root of a workspace is a project of its own only if it has an entry.
  defp starts?(object),
    do: Enum.any?(["main", "module", "browser", "exports"], &is_map_key(object, &1))

  defp objects(paths, read) do
    files =
      ~w(angular.json .angular.json workspace.json project.json package.json ng-package.json)

    for(path <- paths, Path.basename(path) in files, do: {path, object(read, path)})
    |> Enum.split_with(&match?({_, {:ok, _}}, &1))
    |> then(fn {read, unread} ->
      {Map.new(read, fn {path, {:ok, object}} -> {path, object} end),
       for({path, _} <- unread, do: {:invalid, path})}
    end)
  end

  defp object(read, path), do: with({:ok, content} <- read.(path), do: Json.object(content))

  # What the files define: {file, name, root, definition}.
  defp defined({path, %{"projects" => %{} = projects}})
       when path in ["angular.json", ".angular.json", "workspace.json"] do
    for {name, %{} = definition} <- projects,
        do: {path, name, clean(definition["root"]), definition}
  end

  defp defined({path, object}) do
    if Path.basename(path) == "project.json" and
         (is_map(object["targets"]) or is_binary(object["name"])),
       do: [{path, text(object["name"]) || Path.basename(folder(path)), folder(path), object}],
       else: []
  end

  defp project({file, name, root, definition}, context) do
    targets = map(definition["architect"] || definition["targets"])
    kind = if definition["projectType"] == "library", do: "library", else: "application"

    case targets["build"] do
      %{} = build ->
        {configuration, unknown} = configuration(build, name, context.asked)

        options =
          Enum.reduce(
            configuration,
            Map.merge(implied(builder(build), root, definition, context), map(build["options"])),
            &merge(&2, build["configurations"][&1])
          )

        {describe({file, name, root, kind}, definition, options, configuration, context), unknown}

      _ when kind == "library" ->
        {describe({file, name, root, kind}, definition, %{}, [], context), []}

      _ ->
        {nil, [{:not_built, name}]}
    end
  end

  defp builder(build), do: text(build["builder"] || build["executor"]) || ""

  # The files where a build starts that its options do not name: that of
  # an application since Angular 20, before they had to, and that of a library
  # since Angular 22, which its package.json names.
  @application ~r/(@angular\/build|@angular-devkit\/build-angular|@nx\/angular):application\z/

  defp implied("@angular/build:library", root, _definition, context) do
    package = map(context.packages[clean(Path.join(root, "package.json"))])
    %{"exports" => for(path <- exported(package["exports"]), do: clean(Path.join(root, path)))}
  end

  defp implied(builder, root, definition, _context) do
    if builder =~ @application do
      folder = text(definition["sourceRoot"]) || Path.join(root, "src")
      %{"browser" => Path.join(folder, "main.ts"), "index" => Path.join(folder, "index.html")}
    else
      %{}
    end
  end

  # The files for `.` and for paths below it. Without such keys, the whole
  # value is for `.`; of several conditions, the build takes `default`.
  defp exported(%{} = exports) do
    if Enum.any?(exports, fn {key, _} -> String.starts_with?(key, ".") end),
      do: exports |> Enum.sort() |> Enum.flat_map(&(&1 |> elem(1) |> exported_file())),
      else: exported_file(exports)
  end

  defp exported(exports), do: exported_file(exports)

  defp exported_file(path) when is_binary(path),
    do: if(path =~ ~r/(?<!\.d)\.m?ts\z/, do: [path], else: [])

  defp exported_file([_ | _] = paths),
    do: paths |> Enum.flat_map(&exported_file/1) |> Enum.take(1)

  defp exported_file(%{"default" => path}), do: exported_file(path)
  defp exported_file(_), do: []

  defp merge(options, %{} = more), do: Map.merge(options, more)
  defp merge(options, _), do: options

  # As `ng build -c a,b` does it: the later ones win.
  defp configuration(build, name, asked) do
    known = map(build["configurations"])
    wanted = String.split(asked || text(build["defaultConfiguration"]) || "", ",", trim: true)
    {found, missing} = Enum.split_with(wanted, &is_map_key(known, &1))
    {found, for(one <- missing, do: {:unknown_configuration, name, one})}
  end

  defp describe({file, name, root, kind}, definition, options, configuration, context) do
    options = Map.merge(options, packaged(options, root, context))

    main =
      [options["browser"], options["main"], options["server"], map(options["ssr"])["entry"]] ++
        List.wrap(options["polyfills"]) ++
        scripts(options["scripts"]) ++
        List.wrap(options["exports"])

    %{
      name: name,
      kind: kind,
      root: root,
      source_root: clean(definition["sourceRoot"] || root),
      package: nearest(root, context.packages),
      defined_in: file,
      configuration: if(configuration != [], do: Enum.join(configuration, ",")),
      main: for(path <- main, is_binary(path), source?(path), uniq: true, do: placed(path, root)),
      index: index(options["index"]),
      tsconfig: if(path = text(options["tsConfig"]), do: placed(path, root)),
      replaced: replaced(options["fileReplacements"], root)
    }
  end

  # What the page loads besides the application. Those of packages are not in the project.
  defp scripts(list) do
    for script <- List.wrap(list),
        path = text(script) || text(map(script)["input"]),
        "node_modules" not in Path.split(path),
        do: path
  end

  # Polyfills may also be packages, such as `zone.js`.
  defp source?(path), do: Path.extname(path) in ~w(.ts .mts .js .mjs) and path =~ "/"

  # The entry of a library stands in the file of its packager.
  defp packaged(options, root, context) do
    path = placed(text(options["project"]) || "ng-package.json", root)

    case context.objects[path] do
      %{} = object ->
        entry = map(object["lib"])["entryFile"]
        entry = if is_binary(entry), do: entry, else: "src/public_api.ts"
        %{"main" => clean(Path.join(folder(path), entry))}

      nil ->
        %{}
    end
  end

  defp index(%{"input" => path}) when is_binary(path), do: clean(path)
  defp index(path) when is_binary(path), do: clean(path)
  defp index(_), do: nil

  defp replaced(list, root) when is_list(list) do
    for %{} = one <- list,
        from = text(one["replace"] || one["src"]),
        to = text(one["with"] || one["replaceWith"]),
        into: %{},
        do: {placed(from, root), placed(to, root)}
  end

  defp replaced(_, _), do: %{}

  # Nx may write `{projectRoot}` for the folder of the project.
  defp placed(path, root) do
    path
    |> String.replace("{projectRoot}", if(root == "", do: ".", else: root))
    |> String.replace("{workspaceRoot}", ".")
    |> clean()
  end

  defp package_project(path, root, object) do
    %{
      name: text(object["name"]) || if(root == "", do: "project", else: Path.basename(root)),
      kind: if(root == "" and not starts?(object), do: "application", else: "library"),
      root: root,
      source_root: root,
      package: path,
      defined_in: path,
      configuration: nil,
      main: [],
      index: nil,
      tsconfig: nil,
      replaced: %{}
    }
  end

  @doc "The project of a folder that holds only the result of a build."
  @spec built(String.t()) :: project()
  def built(name) do
    package_project("package.json", "", %{"name" => name})
    |> Map.merge(%{package: nil, defined_in: nil})
  end

  defp nearest(root, packages) do
    root
    |> Stream.iterate(&folder/1)
    |> Enum.reduce_while("package.json", fn folder, root_package ->
      path = Path.join(folder, "package.json") |> clean()

      if folder == "" or is_map_key(packages, path),
        do: {:halt, if(folder == "", do: root_package, else: path)},
        else: {:cont, root_package}
    end)
  end

  # Two projects may share a name only across files: the later gets its folder.
  defp named(projects) do
    projects
    |> Enum.sort_by(&{&1.name, &1.root})
    |> Enum.chunk_by(& &1.name)
    |> Enum.flat_map(fn
      [one] -> [one]
      same -> for p <- same, do: %{p | name: "#{p.name} (#{p.root})"}
    end)
  end

  @doc """
  A path as the files of the folder have it: without `./` and `..`. One
  that leads out of the folder ends at its root.
  """
  @spec clean(term()) :: String.t()
  def clean(path) when is_binary(path) do
    # Without the `/`, `~` would be the home folder of whoever runs SDMap.
    case Path.expand("/" <> path) do
      "/" -> ""
      "/" <> inside -> inside
    end
  end

  def clean(_), do: ""

  defp folder(path) do
    case Path.dirname(path) do
      "." -> ""
      folder -> folder
    end
  end
end
