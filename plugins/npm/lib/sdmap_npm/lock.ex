# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapNpm.Lock do
  @moduledoc """
  Reads the lock files of npm, yarn and pnpm into one form.

  A lock file names the exact version of each package that a project
  installs, and which of them each package gets for what it asks for. The
  formats say the second in different ways:

    * `package-lock.json` (npm, versions 1 to 3) gives the place of each
      package in `node_modules`. A package finds another as Node.js does:
      in its own `node_modules`, then in that of each folder above.
    * `yarn.lock` (yarn 1, and the YAML of later versions) lists for each
      package the requests that it answers, such as `rxjs@^7.8.0`.
    * `pnpm-lock.yaml` (pnpm 7 to 9) names the package that each request
      leads to.

  `target/4` answers the question for all of them. Content is untrusted:
  it is only parsed, and what has an unexpected form is left out.
  """

  alias SdmapNpm.Lock.{Npm, Pnpm, Yarn}

  @enforce_keys [:format, :packages, :index]
  defstruct [:format, :packages, :index]

  @typedoc "A package or a folder of the project, by its key in the lock file."
  @type key :: String.t()

  @typedoc """
  A package: its name in the registry, its version, the license if the file
  names it, and what it asks for: a name, the requested range, and whether
  the package also works without it.
  """
  @type package :: %{
          name: String.t(),
          version: String.t() | nil,
          license: String.t() | nil,
          needs: [{String.t(), String.t(), boolean()}]
        }

  @type t :: %__MODULE__{
          format: :npm | :yarn | :pnpm,
          packages: %{key() => package()},
          index: map()
        }

  @doc "The names of the lock files, in the order in which they are looked for."
  @spec files() :: [String.t()]
  def files, do: ["package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml"]

  @doc "Reads the lock file with the name `file`."
  @spec parse(String.t(), binary()) :: {:ok, t()} | {:error, :invalid}
  def parse(file, content) do
    cond do
      not String.valid?(content) -> {:error, :invalid}
      Path.extname(file) == ".json" -> Npm.parse(content)
      file == "yarn.lock" -> Yarn.parse(content)
      true -> Pnpm.parse(content)
    end
  end

  @doc """
  What the package `from`, or the folder of the project `{:folder, path}`
  (`""` for its root), gets for `name` in the range `range`: a package,
  another folder of the project, or `nil` if the file does not say.
  """
  @spec target(t(), key() | {:folder, String.t()}, String.t(), String.t()) ::
          {:package, key()} | {:folder, String.t()} | nil
  def target(%{format: :npm} = lock, from, name, _range), do: Npm.target(lock, from, name)
  def target(%{format: :yarn} = lock, _from, name, range), do: Yarn.target(lock, name, range)
  def target(%{format: :pnpm} = lock, from, name, _range), do: Pnpm.target(lock, from, name)
end
