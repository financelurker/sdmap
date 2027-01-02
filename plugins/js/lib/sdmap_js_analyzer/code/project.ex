# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJsAnalyzer.Code.Project do
  @moduledoc """
  The code of a JavaScript or TypeScript project: the files that its
  applications and libraries start with, and each file that they import,
  with what it declares and what its imports name.

  A file that nothing leads to is not parsed.
  """

  alias SdmapJs.{Constructs, Module, Outline, Resolver}
  alias SdmapSdk.Parallel

  @enforce_keys [:files, :unreached, :tables]
  defstruct [:files, :unreached, :tables]

  @typedoc """
  A file: what it declares, its imports, and what each of them names
  (`targets`, by the name of the file as written). `invalid` says why it
  could not be parsed. `keeps` says whether an import that it does not use
  stays in the code that runs. `missing` are the imports that name no file, with
  their lines.
  """
  @type file :: %{
          outline: Outline.t() | nil,
          module: Module.t(),
          targets: %{String.t() => Resolver.target()},
          missing: [{String.t(), pos_integer()}],
          keeps: boolean(),
          constructs: %{Constructs.construct() => {pos_integer(), non_neg_integer()}},
          invalid: {String.t(), pos_integer()} | nil
        }

  @type t :: %__MODULE__{
          files: %{String.t() => file()},
          unreached: [String.t()],
          tables: %{String.t() => %{String.t() => {String.t(), Module.export()}}}
        }

  @typedoc "An application or library: the files it starts with, and how its imports are resolved."
  @type part :: %{
          id: String.t(),
          main: [String.t()],
          tsconfig: String.t() | nil,
          replaced: %{String.t() => String.t()}
        }

  # How a file is parsed. Plain JavaScript may hold JSX too.
  @languages %{
    ".ts" => [language: :typescript],
    ".mts" => [language: :typescript],
    ".cts" => [language: :typescript],
    ".tsx" => [language: :typescript, jsx: true],
    ".js" => [language: :javascript, jsx: true],
    ".mjs" => [language: :javascript, jsx: true],
    ".cjs" => [language: :javascript, jsx: true],
    ".jsx" => [language: :javascript, jsx: true]
  }

  # What a bundler takes that is no code. The snapshot does not hold it.
  @assets ~w(.css .scss .sass .less .styl .html .svg .png .jpg .jpeg .gif .webp .ico .woff
             .woff2 .ttf .json .txt .md .xml .yaml .yml .wasm .graphql .gql .pdf .mp3 .mp4)

  @empty %Module{imports: [], exports: %{}, stars: []}

  @doc "Whether a file holds code, by its name."
  @spec code?(String.t()) :: boolean()
  def code?(path), do: is_map_key(@languages, Path.extname(path))

  @doc "The language of a file of code: `typescript` or `javascript`."
  @spec language(String.t()) :: String.t()
  def language(path), do: Atom.to_string(@languages[Path.extname(path)][:language])

  @doc """
  Reads the code of `parts`. `homes` names for each file the id of the part that
  holds it, and `read` gives the content of a file. `packages` are the
  packages of the project itself, and `internal` the names that each
  `package.json` has for its own code (see `SdmapJs.Resolver`).
  """
  @spec read(
          [part()],
          %{String.t() => String.t()},
          %{String.t() => Resolver.package()},
          [{String.t(), map()}],
          (String.t() -> {:ok, binary()} | {:error, term()})
        ) :: t()
  def read(parts, homes, packages, internal, read) do
    paths = MapSet.new(Map.keys(homes))

    resolvers =
      for part <- parts, into: %{} do
        options = [
          tsconfig: part.tsconfig,
          read: read,
          packages: packages,
          internal: internal,
          replaced: part.replaced
        ]

        {part.id, Resolver.new(paths, options)}
      end

    data = %{read: read, homes: homes, resolvers: resolvers, other: Resolver.new(paths)}
    code = homes |> Map.keys() |> Enum.filter(&code?/1)
    started = MapSet.new(for part <- parts, part.main == [], do: part.id)
    main = for part <- parts, path <- part.main, code?(path), is_map_key(homes, path), do: path
    first = Enum.uniq(main ++ Enum.filter(code, &(homes[&1] in started)))

    files = Parallel.with_workers(data, &reached(first, %{}, &1))

    %__MODULE__{
      files: files,
      unreached: Enum.sort(Enum.reject(code, &is_map_key(files, &1))),
      tables:
        for(
          {path, file} <- files,
          file.module.stars != [],
          into: %{},
          do: {path, table([path], MapSet.new([path]), path, files, %{})}
        )
    }
  end

  # In waves: the files that those of the wave before import.
  defp reached([], files, _map), do: files

  defp reached(wave, files, map) do
    found = wave |> Parallel.map_with(map, &{&1, file(&1, &2)}) |> Map.new()
    files = Map.merge(files, found)

    next =
      for {_, file} <- found,
          {_, {:file, path}} <- file.targets,
          code?(path),
          not is_map_key(files, path),
          uniq: true,
          do: path

    reached(Enum.sort(next), files, map)
  end

  defp file(path, data) do
    resolver = Map.get(data.resolvers, data.homes[path], data.other)

    with {:ok, text} <- data.read.(path),
         {:parsed, _, {:ok, tree}} <-
           {:parsed, text, SdmapJs.parse_program(text, @languages[Path.extname(path)])} do
      module = Module.read(tree)

      targets =
        for %{source: source} <- module.imports,
            into: %{},
            do: {source, Resolver.resolve(resolver, path, source)}

      missing =
        for %{source: source, offset: offset} <- module.imports,
            targets[source] == nil and Path.extname(source) not in @assets,
            do: {source, text |> SdmapJs.position(offset) |> elem(0)}

      %{
        outline: Outline.read(tree, text),
        module: module,
        targets: targets,
        missing: missing,
        keeps: Resolver.keeps_unused?(resolver),
        constructs: Constructs.count(tree, module),
        invalid: nil
      }
    else
      {:parsed, text, {:error, error}} ->
        {line, _} = SdmapJs.position(text, error.offset)
        unread({Atom.to_string(error.code), line})

      _ ->
        unread({"unreadable", 1})
    end
  end

  defp unread(why),
    do: %{
      outline: nil,
      module: @empty,
      targets: %{},
      missing: [],
      keeps: false,
      constructs: %{},
      invalid: why
    }

  @doc """
  Where a name is declared that an import of `target` takes: the file and the
  name there, `"*"` for the whole file; or the package that it comes from.
  """
  @spec from(t(), Resolver.target(), String.t()) ::
          {:file, String.t(), String.t()} | {:package, String.t(), String.t()} | nil
  def from(project, target, name), do: from(project, target, name, [])

  defp from(project, {:file, path}, name, seen), do: declared(project, path, name, seen)
  defp from(_project, {:package, package}, name, _seen), do: {:package, package, name}
  defp from(_project, nil, _name, _seen), do: nil

  defp declared(_project, path, "*", _seen), do: {:file, path, "*"}

  defp declared(project, path, name, seen) do
    with false <- {path, name} in seen,
         {at, export} <- exported(project, path, name) do
      case export do
        {:local, local} ->
          {:file, at, local}

        {:from, source, there} ->
          from(project, project.files[at].targets[source], there, [{path, name} | seen])
      end
    else
      _ -> nil
    end
  end

  defp exported(%{tables: tables}, path, name) when is_map_key(tables, path),
    do: tables[path][name]

  defp exported(%{files: files}, path, name) do
    case files[path] do
      %{module: %{exports: %{^name => export}}} -> {path, export}
      _ -> nil
    end
  end

  # What a file exports with all that it hands on with `export * from`. A
  # name of its own wins over one that it hands on, and `default` is not
  # handed on.
  defp table([], _seen, _barrel, _files, table), do: table

  defp table(paths, seen, barrel, files, table) do
    table =
      for path <- paths,
          {name, export} <- files[path].module.exports,
          name != "default" or path == barrel,
          reduce: table,
          do: (table -> Map.put_new(table, name, {path, export}))

    next =
      for path <- paths,
          file = files[path],
          source <- file.module.stars,
          {:file, to} <- [file.targets[source]],
          is_map_key(files, to) and to not in seen,
          uniq: true,
          do: to

    table(next, MapSet.union(seen, MapSet.new(next)), barrel, files, table)
  end
end
