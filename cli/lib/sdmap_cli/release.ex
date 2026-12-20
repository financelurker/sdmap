# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Release do
  @moduledoc """
  The license files of the `sdmap` release, which `mix release` puts into its
  `LICENSES/` folder (see the `releases` section of `cli/mix.exs`).

  The release bundles the SDMap projects, Elixir and Erlang/OTP, including the
  Erlang runtime system (ERTS). `license_files/0` names the license texts
  they need; `dependencies/1` lists every application in the release with
  its version and license, sorted by name.
  """

  @typedoc "A license text: its path in the repository and its name in `LICENSES/`."
  @type license_file :: %{source: Path.t(), target: String.t()}

  @typedoc """
  An application in the release: name, version and the licenses from its
  `mix.exs`, or `nil` for applications of Elixir and Erlang/OTP.
  """
  @type application :: {atom(), String.t(), [String.t()] | nil}

  @elixir ~w(eex elixir ex_unit iex logger mix)a

  @doc "The license texts the release carries, sorted by target name."
  @spec license_files() :: [license_file()]
  def license_files do
    [
      %{source: "LICENSES/AGPL-3.0-only.txt", target: "AGPL-3.0-only.txt"},
      %{
        source: "LICENSES/AdditionRef-SDMap-output-exception.txt",
        target: "AdditionRef-SDMap-output-exception.txt"
      },
      %{source: "LICENSES/Apache-2.0.txt", target: "Apache-2.0.txt"},
      %{source: "LICENSES/CC-BY-4.0.txt", target: "CC-BY-4.0.txt"}
    ]
  end

  @doc """
  The Markdown list of the applications in the release, with version and
  license, sorted by name.

  Raises if an application that belongs to neither Elixir nor the
  Erlang/OTP installation running this function declares no license, so
  that a new dependency cannot slip in unlisted.
  """
  @spec dependencies([application()]) :: String.t()
  def dependencies(applications) do
    rows =
      applications
      |> Enum.sort()
      |> Enum.map(fn {app, vsn, licenses} ->
        {origin, licenses} = origin(app, licenses)
        "| `#{app}` | #{vsn} | #{origin} | #{Enum.join(licenses, ", ")} |\n"
      end)

    """
    # Applications in this release

    Every application in this release, with its version and license. The
    license texts are in this folder.

    - SDMap projects: AGPL-3.0-only, except the plugin SDK (`sdmap_sdk`) and
      the specification (`sdmap_spec`, Apache-2.0 for schemas and code,
      CC-BY-4.0 for text).
    - Elixir: Apache-2.0, https://github.com/elixir-lang/elixir
    - Erlang/OTP, including the runtime system (`erts`): Apache-2.0,
      https://github.com/erlang/otp; the components it bundles are listed
      in the SBOM of its release.

    | Application | Version | Part of | License |
    |---|---|---|---|
    """ <> Enum.join(rows)
  end

  defp origin(app, nil) when app in @elixir, do: {"Elixir", ["Apache-2.0"]}

  defp origin(app, nil) do
    if otp?(app),
      do: {"Erlang/OTP", ["Apache-2.0"]},
      else: raise(ArgumentError, "#{app} declares no license in its mix.exs")
  end

  defp origin(app, licenses) do
    if String.starts_with?(Atom.to_string(app), "sdmap_"),
      do: {"SDMap", licenses},
      else: {"Hex package", licenses}
  end

  defp otp?(:erts), do: true

  defp otp?(app) do
    case :code.lib_dir(app) do
      {:error, _} -> false
      dir -> List.starts_with?(dir, :code.root_dir())
    end
  end
end
