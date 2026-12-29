# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.Licenses do
  @moduledoc """
  Checks that every locked dependency comes from Hex or the npm registry
  under an allowed license.

  The locked dependencies of a Mix project are the keys of its `mix.lock`.
  Their licenses are read from `deps/<name>/hex_metadata.config`, which Hex
  writes when it fetches a package, so `mix deps.get` must have run in the
  project. Test tools written in JavaScript lock their packages in a
  `package-lock.json`, which records each package's license itself.
  Allowed licenses are listed in `SdmapTools.Layout.allowed_licenses/0`, and
  those only for JavaScript test tools in `test_tool_licenses/0`.
  """

  alias SdmapTools.Layout

  @typedoc "What is known about one locked dependency of a project."
  @type entry :: %{
          project: String.t(),
          dep: String.t(),
          scm: atom(),
          licenses: [String.t()] | :not_fetched
        }

  @typedoc "A finding: the project, the dependency and what is wrong with it."
  @type issue ::
          {project :: String.t(), dep :: String.t(),
           :not_fetched | {:not_hex, atom()} | {:license, [String.t()]}}

  @doc """
  Checks the given entries and returns the findings sorted. The order of the
  input does not matter.
  """
  @spec check_entries([entry()]) :: [issue()]
  def check_entries(entries) do
    entries
    |> Enum.flat_map(&check_entry/1)
    |> Enum.sort()
  end

  @doc """
  Checks vendored files, each a `{path, license}` pair with `license` `nil`
  if none is declared, and returns the findings sorted.
  """
  @spec check_vendored([{String.t(), String.t() | nil}]) :: [
          {String.t(), {:vendored, String.t() | nil}}
        ]
  def check_vendored(files) do
    allowed = Layout.allowed_licenses()

    files
    |> Enum.reject(fn {_path, license} -> license in allowed end)
    |> Enum.map(fn {path, license} -> {path, {:vendored, license}} end)
    |> Enum.sort()
  end

  @doc """
  Reads the locked dependencies of the project at `dir` (relative to `root`).
  A project without `mix.lock` has no entries.
  """
  @spec read_entries(Path.t(), String.t()) :: {:ok, [entry()]} | {:error, String.t()}
  def read_entries(root, dir) do
    lock_path = Path.join([root, dir, "mix.lock"])

    with {:ok, source} <- read_optional(lock_path),
         {:ok, locked} <- parse_lock(source) do
      entries =
        for {dep, scm} <- locked do
          meta = Path.join([root, dir, "deps", dep, "hex_metadata.config"])
          %{project: dir, dep: dep, scm: scm, licenses: read_licenses(meta)}
        end

      {:ok, entries}
    else
      {:error, reason} -> {:error, "#{lock_path}: #{reason}"}
    end
  end

  @doc """
  Reads the packages locked in the `package-lock.json` at `path` (relative
  to `root`). The project is the lock file's directory. A package counts as
  coming from npm only if it was resolved from the npm registry.
  """
  @spec read_npm_entries(Path.t(), String.t()) :: {:ok, [entry()]} | {:error, String.t()}
  def read_npm_entries(root, path) do
    with {:ok, source} <- File.read(Path.join(root, path)),
         {:ok, %{"packages" => packages}} when is_map(packages) <- JSON.decode(source) do
      entries =
        for {"node_modules/" <> _ = key, package} <- packages do
          %{
            project: Path.dirname(path),
            dep: key |> String.split("node_modules/") |> List.last(),
            scm: npm_scm(package["resolved"]),
            licenses: npm_licenses(package["license"])
          }
        end

      {:ok, Enum.sort(entries)}
    else
      {:error, reason} -> {:error, "#{path}: #{inspect(reason)}"}
      _ -> {:error, "#{path}: not a package-lock.json with packages"}
    end
  end

  defp npm_scm("https://registry.npmjs.org/" <> _), do: :npm
  defp npm_scm(_), do: :unknown

  defp npm_licenses(license) when is_binary(license), do: [license]
  defp npm_licenses(_), do: []

  @doc """
  Parses the source of a `mix.lock` without evaluating it and returns each
  dependency name with the SCM it is locked to, such as `:hex` or `:git`.
  """
  @spec parse_lock(binary()) :: {:ok, [{String.t(), atom()}]} | {:error, String.t()}
  def parse_lock(""), do: {:ok, []}

  def parse_lock(source) do
    case Code.string_to_quoted(source, emit_warnings: false) do
      {:ok, {:%{}, _, pairs}} ->
        {:ok, pairs |> Enum.map(&lock_pair/1) |> Enum.sort()}

      _ ->
        {:error, "not a valid mix.lock"}
    end
  end

  # Lock keys are quoted keywords such as `"jason":`, which parse as atoms.
  defp lock_pair({dep, {:{}, _, [scm | _]}}) when is_atom(scm), do: {to_string(dep), scm}
  defp lock_pair({dep, _}), do: {to_string(dep), :unknown}

  defp read_optional(path) do
    case File.read(path) do
      {:ok, source} -> {:ok, source}
      {:error, :enoent} -> {:ok, ""}
      {:error, reason} -> {:error, inspect(reason)}
    end
  end

  defp read_licenses(meta_path) do
    case :file.consult(String.to_charlist(meta_path)) do
      {:ok, terms} ->
        terms
        |> List.keyfind("licenses", 0, {"licenses", []})
        |> elem(1)
        |> Enum.sort()

      {:error, _} ->
        :not_fetched
    end
  end

  defp check_entry(%{project: p, dep: d, scm: scm}) when scm not in [:hex, :npm],
    do: [{p, d, {:not_hex, scm}}]

  defp check_entry(%{project: p, dep: d, licenses: :not_fetched}), do: [{p, d, :not_fetched}]

  defp check_entry(%{project: p, dep: d, scm: scm, licenses: licenses}) do
    allowed =
      Layout.allowed_licenses() ++ if(scm == :npm, do: Layout.test_tool_licenses(), else: [])

    if licenses != [] and Enum.all?(licenses, &(&1 in allowed)),
      do: [],
      else: [{p, d, {:license, licenses}}]
  end
end
