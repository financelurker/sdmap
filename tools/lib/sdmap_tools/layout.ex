# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.Layout do
  @moduledoc """
  The repository layout the checks enforce.

  Folders follow license boundaries:

    * `spec/`: Apache-2.0 for schemas and code, CC-BY-4.0 for Markdown text
    * `sdk/`: Apache-2.0
    * `agents/`: Apache-2.0 (the agent skill and `AGENTS.md` snippet,
      which users copy into their own repositories)
    * everything else (`core/`, `cli/`, `plugins/`, `libs/`, `tools/`,
      repository root): AGPL-3.0-only

  The files that the web map output copies into every output
  (`plugins/webmap/priv/app/`) are AGPL-3.0-only with the SDMap Output
  Exception, so that an output belongs to whoever generated it. No other
  file may carry the exception.

  Third-party files copied into the repository live in a folder named
  `vendor/` and keep their own license, which `REUSE.toml` declares and which
  must be on the dependency license allowlist.

  Dependencies between projects point one way only:
  `spec <- sdk <- core <- cli`. The core may also depend on `libs/reach`,
  which holds the chain rules it shares with the outputs, and on
  `libs/lifecycle`, which finds what entries do to stored data. Libraries in
  `libs/` hold parsing code that
  several plugins share and depend on `spec`, `sdk` and other libraries,
  without cycles (`SdmapTools.DepGraph` checks them). Plugins depend
  on `spec`, `sdk` and libraries, never on each other. The CLI may also
  depend on plugins and libraries, because it bundles the built-in plugins.
  No Apache-2.0 project may depend on an AGPL-3.0-only project.
  """

  @checked_extensions ~w(.ex .exs .erl .hrl .yml .yaml .md .json .java .js .html .css .sh)
  @skipped_dirs ~w(.git _build deps doc cover tmp .elixir_ls LICENSES plts node_modules test-results)

  @allowed_deps %{
    "spec" => [],
    "sdk" => ["spec"],
    "core" => ["spec", "sdk", "libs/reach", "libs/lifecycle"],
    "cli" => ["spec", "sdk", "core", "plugins/*", "libs/*"],
    "tools" => []
  }
  @plugin_deps ["spec", "sdk", "libs/*"]
  @lib_deps ["spec", "sdk", "libs/*"]

  @allowed_licenses ~w(MIT Apache-2.0 BSD-2-Clause BSD-3-Clause ISC)

  @output_license "AGPL-3.0-only WITH AdditionRef-SDMap-output-exception"

  @doc "File extensions whose files must carry an SPDX header."
  @spec checked_extensions() :: [String.t()]
  def checked_extensions, do: @checked_extensions

  @doc "Directory names that are never scanned, wherever they appear."
  @spec skipped_dirs() :: [String.t()]
  def skipped_dirs, do: @skipped_dirs

  @doc "Licenses that dependencies may use, as SPDX identifiers."
  @spec allowed_licenses() :: [String.t()]
  def allowed_licenses, do: @allowed_licenses

  @doc """
  Licenses allowed besides for the JavaScript test tools, which are not
  shipped: BlueOak-1.0.0 is permissive, ESLint depends on packages under it.
  """
  @spec test_tool_licenses() :: [String.t()]
  def test_tool_licenses, do: ["BlueOak-1.0.0"]

  @doc """
  The SPDX license identifier a file must declare, given its path relative to
  the repository root with `/` separators.
  """
  @spec expected_license(String.t()) :: String.t()
  def expected_license("spec/" <> _ = path) do
    if Path.extname(path) == ".md", do: "CC-BY-4.0", else: "Apache-2.0"
  end

  def expected_license("sdk/" <> _), do: "Apache-2.0"
  def expected_license("agents/" <> _), do: "Apache-2.0"
  def expected_license("plugins/webmap/priv/app/" <> _), do: @output_license
  def expected_license(_path), do: "AGPL-3.0-only"

  @doc """
  Whether a file is a vendored third-party file: some folder on its path,
  relative to the repository root, is named `vendor`.
  """
  @spec vendored?(String.t()) :: boolean()
  def vendored?(path), do: path |> Path.split() |> Enum.drop(-1) |> Enum.member?("vendor")

  @doc """
  The sibling projects that the project at `project` (for example `"core"` or
  `"plugins/git"`) may depend on, or `:error` for an unknown project. The
  entries `"plugins/*"` and `"libs/*"` stand for every plugin and every
  library.
  """
  @spec allowed_deps(String.t()) :: {:ok, [String.t()]} | :error
  def allowed_deps("plugins/" <> name) when name != "", do: {:ok, @plugin_deps}
  def allowed_deps("libs/" <> name) when name != "", do: {:ok, @lib_deps}
  def allowed_deps(project), do: Map.fetch(@allowed_deps, project)

  @doc "Whether `dep` is covered by a list returned from `allowed_deps/1`."
  @spec dep_allowed?([String.t()], String.t()) :: boolean()
  def dep_allowed?(allowed, "plugins/" <> name = dep) when name != "",
    do: dep in allowed or "plugins/*" in allowed

  def dep_allowed?(allowed, "libs/" <> name = dep) when name != "",
    do: dep in allowed or "libs/*" in allowed

  def dep_allowed?(allowed, dep), do: dep in allowed

  @doc """
  Lists the Mix projects of the repository at `root`, as paths relative to
  `root`, sorted.
  """
  @spec projects(Path.t()) :: [String.t()]
  def projects(root) do
    top = for name <- Map.keys(@allowed_deps), mix_project?(root, name), do: name

    nested = for dir <- ["libs", "plugins"], project <- subprojects(root, dir), do: project
    Enum.sort(top ++ nested)
  end

  defp subprojects(root, dir) do
    case File.ls(Path.join(root, dir)) do
      {:ok, names} -> for n <- names, mix_project?(root, dir <> "/" <> n), do: dir <> "/" <> n
      {:error, _} -> []
    end
  end

  defp mix_project?(root, project), do: File.regular?(Path.join([root, project, "mix.exs"]))
end
