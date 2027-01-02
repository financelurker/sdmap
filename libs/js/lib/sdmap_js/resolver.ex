# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Resolver do
  @moduledoc """
  Which file an import names, as the TypeScript compiler and the bundlers
  find it (`"moduleResolution": "bundler"`): relative to the file, by the
  `paths` and `baseUrl` of `tsconfig.json`, or as a package.

  It only looks up the files that it was given, and never the disk. All
  paths are relative to the folder of the project, without `./` and `..`.
  """

  import SdmapJs.Json, only: [map: 1, text: 1]

  alias SdmapJs.Json

  @enforce_keys [:files, :base, :paths, :packages, :replaced]
  defstruct [:files, :base, :paths, :packages, :replaced]

  @typedoc """
  A package whose code is in the project: its folder, its `package.json`,
  and the file where it starts, if known.
  """
  @type package :: %{root: String.t(), object: map(), main: String.t() | nil}

  @opaque t :: %__MODULE__{
            files: MapSet.t(String.t()),
            base: String.t() | nil,
            paths: names(),
            packages: %{String.t() => package()},
            replaced: %{String.t() => String.t()}
          }

  # Names with what they stand for, those with a `*` apart.
  @typep names :: %{
           exact: %{String.t() => term()},
           patterns: [{integer(), String.t(), String.t(), term()}]
         }

  @typedoc """
  What an import names: a file of the project, a package outside of it
  (its name without the path in it), or nothing that is known.
  """
  @type target :: {:file, String.t()} | {:package, String.t()} | nil

  # More configurations do not extend each other.
  @max_extends 16

  @extensions ~w(.ts .tsx .d.ts .mts .cts .d.mts .d.cts .js .jsx .mjs .cjs .vue .svelte)

  # A file may be named as it is called after the compiler has run.
  @compiled %{
    ".js" => ~w(.ts .tsx .d.ts .jsx),
    ".jsx" => ~w(.tsx .d.ts),
    ".mjs" => ~w(.mts .d.mts),
    ".cjs" => ~w(.cts .d.cts)
  }

  @doc """
  Prepares the answers for the `files` of a project.

    * `:tsconfig`: the path of its configuration, and `:read`, a function that
      gives the content of a file as `{:ok, content}` or an error
    * `:packages`: the packages whose code is in the project, by name
    * `:replaced`: the files that the build takes instead of others

      iex> read = fn "tsconfig.json" -> {:ok, ~s({"compilerOptions": {"paths": {"@app/*": ["src/*"]}}})} end
      iex> resolver = SdmapJs.Resolver.new(["src/a.ts", "src/b/index.ts"], tsconfig: "tsconfig.json", read: read)
      iex> for source <- ["./b", "@app/a", "rxjs/operators", "./c"], do: SdmapJs.Resolver.resolve(resolver, "src/a.ts", source)
      [{:file, "src/b/index.ts"}, {:file, "src/a.ts"}, {:package, "rxjs"}, nil]
  """
  @spec new(Enumerable.t(), keyword()) :: t()
  def new(files, opts \\ []) do
    {base, paths} = config(opts[:tsconfig], opts[:read], @max_extends)

    %__MODULE__{
      files: MapSet.new(files),
      base: base,
      paths: names(paths),
      packages: opts[:packages] || %{},
      replaced: opts[:replaced] || %{}
    }
  end

  # Of the names with a `*`, the longest start comes first, as the compiler prefers it.
  defp names(map) do
    {patterns, exact} = Enum.split_with(map, fn {name, _} -> String.contains?(name, "*") end)
    %{exact: Map.new(exact), patterns: patterns |> Enum.map(&pattern/1) |> Enum.sort()}
  end

  defp pattern({name, targets}) do
    [prefix, suffix] = String.split(name, "*", parts: 2)
    {-byte_size(prefix), prefix, suffix, targets}
  end

  # What a name stands for, and what its `*` does.
  defp named(%{exact: exact}, name) when is_map_key(exact, name), do: {exact[name], "*"}

  defp named(%{patterns: patterns}, name) do
    Enum.find_value(patterns, {[], "*"}, fn {_, prefix, suffix, targets} ->
      if star = star(name, prefix, suffix), do: {targets, star}
    end)
  end

  # What stands for the `*`.
  defp star(name, prefix, suffix) do
    size = byte_size(name) - byte_size(prefix) - byte_size(suffix)

    if size >= 0 and String.starts_with?(name, prefix) and String.ends_with?(name, suffix),
      do: binary_part(name, byte_size(prefix), size)
  end

  defp filled(targets, star),
    do: Enum.map(targets, &(&1 |> String.replace("*", star, global: false) |> clean()))

  @doc """
  What `source` names in an import of the file `from`.
  """
  @spec resolve(t(), String.t(), String.t()) :: target()
  def resolve(%__MODULE__{} = resolver, from, source) do
    source = source |> String.split(["?", "#"], parts: 2) |> plain(source)

    cond do
      relative?(source) -> found(file(resolver, join(Path.dirname(from), source)), resolver)
      String.starts_with?(source, "/") or source =~ ~r/\A[a-z]+:\/\// -> nil
      true -> found(mapped(resolver, source) || based(resolver, source), resolver, source)
    end
  end

  # Bundlers take `./a.svg?raw`; `#internal` is an import of its own.
  defp plain(["", _], source), do: source
  defp plain([path | _], _), do: path

  defp relative?(source), do: source in [".", ".."] or String.starts_with?(source, ["./", "../"])

  defp found(nil, _resolver), do: nil
  defp found(path, resolver), do: {:file, Map.get(resolver.replaced, path, path)}

  defp found(nil, resolver, source) do
    {name, inner} = package(source)

    with %{} = package <- resolver.packages[name],
         path when path != nil <- inside(resolver, package, inner) do
      found(path, resolver)
    else
      _ -> {:package, name}
    end
  end

  defp found(path, resolver, _source), do: found(path, resolver)

  defp package("@" <> _ = source) do
    case String.split(source, "/", parts: 3) do
      [scope, name, inner] -> {scope <> "/" <> name, inner}
      _ -> {source, nil}
    end
  end

  defp package(source) do
    case String.split(source, "/", parts: 2) do
      [name, inner] -> {name, inner}
      _ -> {source, nil}
    end
  end

  ## Packages of the project

  defp inside(resolver, package, inner) do
    exported =
      package.object["exports"]
      |> entry(inner)
      |> Enum.find_value(&file(resolver, join(package.root, &1)))

    exported || if inner, do: below(resolver, package, inner), else: start(resolver, package)
  end

  defp start(resolver, package) do
    package.main ||
      Enum.find_value(["types", "module", "main"], fn field ->
        if path = text(package.object[field]), do: file(resolver, join(package.root, path))
      end) || file(resolver, package.root)
  end

  # A part of a library of Angular has a folder of its own.
  defp below(resolver, package, inner) do
    folder = join(package.root, inner)

    file(resolver, folder) ||
      Enum.find_value(
        ~w(src/public_api src/public-api src/index public_api public-api),
        fn name ->
          file(resolver, join(folder, name))
        end
      )
  end

  # The files that `exports` names for a path, in the order to try them.
  # Without keys that begin with `.`, the whole value is for the package.
  defp entry(exports, inner) do
    path = if inner, do: "./" <> inner, else: "."

    by_path? =
      is_map(exports) and Enum.any?(exports, fn {key, _} -> String.starts_with?(key, ".") end)

    {to, star} = named(names(if by_path?, do: exports, else: %{"." => exports}), path)
    to |> files() |> filled(star)
  end

  # Of several conditions, those that lead to source code come first.
  @conditions ~w(types import module default require)

  defp files(path) when is_binary(path), do: [path]
  defp files(paths) when is_list(paths), do: Enum.flat_map(paths, &files/1)
  defp files(%{} = conditions), do: Enum.flat_map(@conditions, &files(conditions[&1]))
  defp files(_), do: []

  ## The configuration

  defp mapped(resolver, source) do
    {targets, star} = named(resolver.paths, source)
    targets |> filled(star) |> Enum.find_value(&file(resolver, &1))
  end

  defp based(%{base: nil}, _source), do: nil
  defp based(resolver, source), do: file(resolver, join(resolver.base, source))

  # The base folder and the paths, each of the first configuration that has it.
  defp config(nil, _read, _left), do: {nil, %{}}
  defp config(_path, _read, 0), do: {nil, %{}}

  defp config(path, read, left) do
    case with({:ok, content} <- read.(path), do: Json.object(content)) do
      {:ok, object} -> config(object, path, read, left)
      _ -> {nil, %{}}
    end
  end

  defp config(object, path, read, left) do
    folder = Path.dirname(path)
    options = map(object["compilerOptions"])
    {base, paths} = object["extends"] |> List.wrap() |> extended(folder, read, left)
    base = if own = text(options["baseUrl"]), do: join(folder, own), else: base

    case options["paths"] do
      %{} = own ->
        {base,
         for {name, [_ | _] = targets} <- own, into: %{} do
           {name, for(target <- targets, is_binary(target), do: join(base || folder, target))}
         end}

      _ ->
        {base, paths}
    end
  end

  # Of several, the last wins. Those of packages are not in the project.
  defp extended(files, folder, read, left) do
    for file <- files, is_binary(file), relative?(file), reduce: {nil, %{}} do
      {base, paths} ->
        file = if Path.extname(file) == ".json", do: file, else: file <> ".json"
        {own_base, own_paths} = config(join(folder, file), read, left - 1)
        {own_base || base, if(own_paths == %{}, do: paths, else: own_paths)}
    end
  end

  ## Files

  # A file, or the one that stands for a folder.
  defp file(resolver, path) do
    extension = Path.extname(path)
    stem = binary_part(path, 0, byte_size(path) - byte_size(extension))

    candidates =
      for(e <- Map.get(@compiled, extension, []), do: stem <> e) ++
        [path] ++
        for(e <- @extensions, do: path <> e) ++
        for(e <- @extensions, do: join(path, "index" <> e))

    Enum.find(candidates, &(&1 in resolver.files))
  end

  defp join(folder, path), do: clean(Path.join(folder, path))

  defp clean(path) do
    # Without the `/`, `~` would be the home folder of whoever runs SDMap.
    case Path.expand("/" <> path) do
      "/" -> ""
      "/" <> inside -> inside
    end
  end
end
