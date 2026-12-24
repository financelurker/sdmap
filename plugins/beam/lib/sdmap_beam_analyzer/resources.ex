# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.Resources do
  @moduledoc """
  The files that the applications of a release ship in `priv/`, as
  `resource_file`s, and the modules that read them while they were
  compiled (see the specification's "Attributes of BEAM elements").

  Each file of `priv/` of an application that Erlang/OTP and Elixir do
  not ship is a `resource_file` of the layer `resources` under the
  application's `library`. Its key is the application's name and the
  file's path in it, such as `sdmap_webmap/priv/app/index.html`, without
  the version, so that the same file has the same key in every release.
  Its attributes are `path` (the file's path in the release), `size`,
  `sha256` and `media_type` (`SdmapFiles.media_type/1`).

  A module that names such a file with Elixir's `@external_resource`
  `reads_resource` it, with `compile_time: true`. The path that the
  module records is that of the machine that compiled it, so only its
  part from a folder `priv/` on is compared with the files of the
  module's own application; nothing of the rest reaches the map. A path
  outside `priv/`, such as a file of the sources, gives no link.
  """

  alias SdmapSdk.{Element, Link}

  @doc """
  The resource files among `items`, the items of a release. `apps` are
  the release's applications (with `dir`, `name`, `otp?` and their
  `library` `element`).
  """
  @spec files([map()], [map()], String.t()) :: [Element.t()]
  def files(items, apps, source) do
    by_dir = for app <- apps, not app.otp?, into: %{}, do: {app.dir, app}

    for item <- items,
        [_, dir, path] <- [Regex.run(~r{^lib/([^/]+)/(priv/.+)$}, item.key)],
        app = by_dir[dir],
        app != nil do
      Element.new("resource_file", source, app.name <> "/" <> path,
        name: path,
        parent: app.element.id,
        layers: ["resources"],
        attributes:
          Map.reject(
            %{
              "path" => item.key,
              "size" => item.size,
              "sha256" => item.sha256,
              "media_type" => SdmapFiles.media_type(path)
            },
            fn {_k, v} -> is_nil(v) end
          )
      )
    end
  end

  @doc """
  The `reads_resource` links from the units of `modules` (each with its
  application) to the resource `files` that their `@external_resource`
  names.
  """
  @spec links([{map(), SdmapBeam.Module.t()}], [Element.t()], String.t()) :: [Link.t()]
  def links(modules, files, source) do
    by_key = Map.new(files, &{&1.key, &1.id})

    for {app, module} <- modules,
        path <- module.external_resources,
        id = Enum.find_value(below_priv(path), &by_key[app.name <> "/priv/" <> &1]),
        id != nil,
        uniq: true do
      Link.new("reads_resource", Element.new("unit", source, module.name).id, id, %{
        "compile_time" => true
      })
    end
  end

  @doc """
  The paths that a path can name below a folder `priv/`, from the first
  such folder on, after `.` and `..` are resolved.

      iex> SdmapBeamAnalyzer.Resources.below_priv("/build/spec/lib/../priv/schemas/map.json")
      ["schemas/map.json"]
      iex> SdmapBeamAnalyzer.Resources.below_priv("priv/static/priv/a.txt")
      ["static/priv/a.txt", "a.txt"]
      iex> SdmapBeamAnalyzer.Resources.below_priv("vendor/entities.json")
      []
  """
  @spec below_priv(String.t()) :: [String.t()]
  def below_priv(path) do
    segments =
      path
      |> String.replace("\\", "/")
      |> String.split("/")
      |> Enum.reduce([], fn
        segment, acc when segment in ["", "."] -> acc
        "..", acc -> Enum.drop(acc, 1)
        segment, acc -> [segment | acc]
      end)
      |> Enum.reverse()

    for {"priv", i} <- Enum.with_index(segments),
        rest = Enum.drop(segments, i + 1),
        rest != [],
        do: Enum.join(rest, "/")
  end
end
