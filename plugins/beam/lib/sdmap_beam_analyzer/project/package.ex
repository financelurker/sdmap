# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Project.Package do
  @moduledoc """
  The [package URL](https://github.com/package-url/purl-spec) of a library
  of Elixir or Erlang: a package of Hex, or a revision of a Git repository.
  """

  @doc """
  The purl of a package of Hex in a repository: `hexpm`, one of an
  organization (`hexpm:acme`), or `nil` for another one, since its address
  is not known.

      iex> SdmapBeamAnalyzer.Project.Package.hex("jason", "1.4.4", "hexpm")
      "pkg:hex/jason@1.4.4"
      iex> SdmapBeamAnalyzer.Project.Package.hex("billing", "2.0.0", "hexpm:acme")
      "pkg:hex/acme/billing@2.0.0"
      iex> SdmapBeamAnalyzer.Project.Package.hex("meck", nil, "hexpm")
      "pkg:hex/meck"
      iex> SdmapBeamAnalyzer.Project.Package.hex("billing", "2.0.0", "internal")
      nil
  """
  @spec hex(String.t(), String.t() | nil, String.t()) :: String.t() | nil
  def hex(package, version, "hexpm"), do: "pkg:hex/" <> text(package) <> at(version)

  def hex(package, version, "hexpm:" <> organization),
    do: "pkg:hex/" <> text(organization) <> "/" <> text(package) <> at(version)

  def hex(_package, _version, _repository), do: nil

  @doc """
  The purl of a library from a Git repository.

      iex> SdmapBeamAnalyzer.Project.Package.git("esip", "https://github.com/processone/esip.git", "1f2e")
      "pkg:github/processone/esip@1f2e"
      iex> SdmapBeamAnalyzer.Project.Package.git("esip", "git@github.com:processone/esip", "1f2e")
      "pkg:github/processone/esip@1f2e"
      iex> SdmapBeamAnalyzer.Project.Package.git("esip", "https://git.example.org/esip", "1f2e")
      "pkg:generic/esip@1f2e?vcs_url=git%2Bhttps%3A%2F%2Fgit.example.org%2Fesip%401f2e"
  """
  @spec git(String.t(), String.t(), String.t() | nil) :: String.t()
  def git(name, url, revision) do
    case Regex.run(~r{[/@](github\.com|bitbucket\.org)[:/]([^/]+)/([^/]+?)(?:\.git)?/?\z}, url) do
      [_, host, owner, repository] ->
        [type, _] = String.split(host, ".")
        path = Enum.map_join([owner, repository], "/", &(&1 |> String.downcase() |> text()))
        "pkg:#{type}/#{path}" <> at(revision)

      nil ->
        address = "git+" <> url <> if(revision, do: "@" <> revision, else: "")
        "pkg:generic/" <> text(name) <> at(revision) <> "?vcs_url=" <> text(address)
    end
  end

  defp at(nil), do: ""
  defp at(version), do: "@" <> text(version)

  defp text(text), do: URI.encode(text, &URI.char_unreserved?/1)
end
