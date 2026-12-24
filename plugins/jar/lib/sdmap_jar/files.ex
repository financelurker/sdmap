# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Files do
  @moduledoc """
  The files that an artifact ships besides its classes, as `resource_file`s
  (see the specification's "Attributes of Spring elements"), so that
  analyzers of their content, such as `html`, find them and read them
  through the source (`SdmapJar.Connector.file_reader/1`).

  A file is one of the artifact's own if it lies below the classpath root
  (`BOOT-INF/classes/`, `WEB-INF/classes/`, or the root of a plain JAR)
  and is no class file, no Maven metadata (`META-INF/maven/`) and not the
  manifest; in a plain JAR, nothing below `BOOT-INF/` or `WEB-INF/`. Its
  key is its path below the classpath root. In a WAR, the files of the web
  application outside `WEB-INF/classes/`, `WEB-INF/lib/` and `META-INF/`
  count too, keyed by `/` and their path in the WAR. An EAR has none: it
  holds its files in its modules.

  Each is a `resource_file` of the layer `resources`, a child of the
  artifact, with the attributes `path` (the entry's full name in the
  archive), `size`, `sha256` and `media_type` (`SdmapFiles.media_type/1`).
  A template is a file too: the analyzer of its framework adds the
  `template` that represents it.
  """

  alias SdmapJavaArchive.Zip
  alias SdmapSdk.{Diagnostic, Element}

  @doc """
  The resource files of the archive `bytes` with `entries`, whose own
  classes lie below `classes_prefix` (`nil` for an EAR), as children of
  `artifact`, and a warning for each entry that cannot be read.
  """
  @spec resources(binary(), [Zip.entry()], String.t() | nil, Element.t(), map()) ::
          {[Element.t()], [Diagnostic.t()]}
  def resources(_bytes, _entries, nil, _artifact, _loc), do: {[], []}

  def resources(bytes, entries, prefix, artifact, loc) do
    found =
      for e <- entries, key = key(e.name, prefix), key != nil do
        case Zip.read(bytes, e) do
          {:ok, content} ->
            {:ok, resource(artifact, key, e.name, content)}

          {:error, reason} ->
            {:error,
             Diagnostic.warning(
               :skipped_entry,
               "skipped an entry: #{reason}",
               Map.put(loc, "entry", e.name)
             )}
        end
      end

    {for({:ok, r} <- found, do: r), for({:error, d} <- found, do: d)}
  end

  @doc """
  The key of a file of the archive by its entry `name`, given the prefix of
  the classpath root, or `nil` if it is none of the artifact's own files.

      iex> SdmapJar.Files.key("BOOT-INF/classes/templates/a.html", "BOOT-INF/classes/")
      "templates/a.html"
      iex> SdmapJar.Files.key("BOOT-INF/classes/io/A.class", "BOOT-INF/classes/")
      nil
      iex> SdmapJar.Files.key("static/index.html", "WEB-INF/classes/")
      "/static/index.html"
      iex> SdmapJar.Files.key("WEB-INF/lib/a.jar", "WEB-INF/classes/")
      nil
      iex> SdmapJar.Files.key("META-INF/MANIFEST.MF", "")
      nil
  """
  @spec key(String.t(), String.t()) :: String.t() | nil
  def key(name, prefix) do
    path = String.replace_prefix(name, prefix, "")

    cond do
      String.starts_with?(name, prefix) and own_file?(path, prefix) -> path
      prefix == "WEB-INF/classes/" and web_file?(name) -> "/" <> name
      true -> nil
    end
  end

  defp web_file?(name) do
    not String.starts_with?(name, ["WEB-INF/classes/", "WEB-INF/lib/", "META-INF/"]) and
      not String.ends_with?(name, ".class")
  end

  defp own_file?(path, prefix) do
    not String.ends_with?(path, ".class") and
      not String.starts_with?(path, "META-INF/maven/") and
      path != "META-INF/MANIFEST.MF" and
      (prefix != "" or not String.starts_with?(path, ["BOOT-INF/", "WEB-INF/"]))
  end

  defp resource(artifact, key, name, content) do
    Element.new("resource_file", artifact.source, key,
      name: key,
      parent: artifact.id,
      layers: ["resources"],
      attributes:
        Map.reject(
          %{
            "path" => name,
            "size" => byte_size(content),
            "sha256" => SdmapSpec.Id.digest(content),
            "media_type" => SdmapFiles.media_type(key)
          },
          fn {_k, v} -> is_nil(v) end
        )
    )
  end
end
