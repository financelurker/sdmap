# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapFiles do
  @moduledoc """
  Files and classpath resources that code reads and writes, as the map
  holds them, shared by the analyzers that find such access (`java_io`
  for the JDK, `spring` for Spring's resources), so that each finds the
  same contract for the same path.

    * `location/2` tells a file from a resource in the classpath by the
      location's prefix (`file:`, `classpath:`, `classpath*:`).
    * `contract/3` gives the contract of a file path, as the
      specification's technology `file` defines it: a path whose file
      name is fixed is the contract, a path whose file name varies stands
      for its folder with the file name as one of its patterns, and a
      folder the code lists is the folder.
    * `dataset/4` builds the `dataset` element of such a contract, and
      `trigger/4` the `trigger` element of files arriving there.
    * `resource_files/2` and `resources/3` find the `resource_file`
      elements a name in the classpath reads.
    * `media_type/1` gives the `media_type` of a resource file by the
      extension of its path.

  Everything here is a pure function of its arguments.
  """

  alias SdmapSdk.Element
  alias SdmapSpec.{Contract, Pattern}

  @media_types %{
    ".css" => "text/css",
    ".eot" => "application/vnd.ms-fontobject",
    ".gif" => "image/gif",
    ".htm" => "text/html",
    ".html" => "text/html",
    ".ico" => "image/vnd.microsoft.icon",
    ".jpeg" => "image/jpeg",
    ".jpg" => "image/jpeg",
    ".js" => "text/javascript",
    ".json" => "application/json",
    ".png" => "image/png",
    ".properties" => "text/x-java-properties",
    ".sql" => "application/sql",
    ".svg" => "image/svg+xml",
    ".ttf" => "font/ttf",
    ".txt" => "text/plain",
    ".woff" => "font/woff",
    ".woff2" => "font/woff2",
    ".xml" => "application/xml",
    ".yaml" => "application/yaml",
    ".yml" => "application/yaml"
  }

  @typedoc """
  Where a location is: a file by its path, a resource in the classpath
  by its name (and the package, as a path such as `io/sdmap/app`, that a
  relative name is looked up in first, or nil), or elsewhere (`https:`,
  `jar:` and other schemes).
  """
  @type location ::
          {:file, String.t()} | {:classpath, String.t(), String.t() | nil} | :other

  @typedoc """
  How a location without a prefix is read: as a file, as a resource from
  the root of the classpath, or as a resource relative to a package
  unless it starts with `/` (as `Class.getResource` reads it).
  """
  @type default :: :file | :classpath | {:classpath, String.t()}

  @typedoc "Where a value of an address came from: a key of a configuration file."
  @type source :: %{key: String.t(), file: String.t(), profile: String.t() | nil}

  @doc """
  Where a location is.

      iex> SdmapFiles.location("classpath:/rates/eur.csv", :file)
      {:classpath, "rates/eur.csv", nil}
      iex> SdmapFiles.location("file:/var/in/orders.csv", :classpath)
      {:file, "/var/in/orders.csv"}
      iex> SdmapFiles.location("defaults.json", {:classpath, "io/sdmap/app"})
      {:classpath, "defaults.json", "io/sdmap/app"}
      iex> SdmapFiles.location("https://example.org/a.csv", :file)
      :other
      iex> SdmapFiles.location("C:/data/a.csv", :file)
      {:file, "C:/data/a.csv"}
  """
  @spec location(String.t(), default()) :: location()
  def location(text, default) do
    cond do
      String.starts_with?(text, "classpath*:") -> {:classpath, strip(text, "classpath*:"), nil}
      String.starts_with?(text, "classpath:") -> {:classpath, strip(text, "classpath:"), nil}
      String.starts_with?(text, "file:") -> {:file, file_url(text)}
      Regex.match?(~r/^[A-Za-z][A-Za-z0-9+.-]+:/, text) -> :other
      true -> without_prefix(text, default)
    end
  end

  defp without_prefix(text, :file), do: {:file, text}
  defp without_prefix(text, :classpath), do: {:classpath, String.trim_leading(text, "/"), nil}

  defp without_prefix(text, {:classpath, package}) do
    if String.starts_with?(text, "/"),
      do: {:classpath, String.trim_leading(text, "/"), nil},
      else: {:classpath, text, package}
  end

  defp strip(text, prefix),
    do: text |> String.replace_prefix(prefix, "") |> String.trim_leading("/")

  # `file:/a`, `file:///a` and `file://localhost/a` are `/a`.
  defp file_url(text) do
    rest = String.replace_prefix(text, "file:", "")

    cond do
      String.starts_with?(rest, "///") -> String.replace_prefix(rest, "//", "")
      String.starts_with?(rest, "//localhost/") -> String.replace_prefix(rest, "//localhost", "")
      true -> rest
    end
  end

  @doc """
  The contract of a file path, as its address (the canonical path,
  `SdmapSpec.Pattern.file_path/1`) and file name patterns, or nil if no
  segment of the path is free of wildcards. `form` is `:file` for a file,
  or for the folder of files whose names vary, and `:folder` for a folder
  the code lists, whose files match `globs`.

      iex> SdmapFiles.contract("/var/reports/daily.txt", :file, [])
      {"/var/reports/daily.txt", []}
      iex> SdmapFiles.contract("/out/orders/{}.csv", :file, [])
      {"/out/orders/", ["{}.csv"]}
      iex> SdmapFiles.contract("/in/orders", :folder, ["*.csv"])
      {"/in/orders/", ["*.csv"]}
      iex> SdmapFiles.contract("{}/{}.csv", :file, [])
      nil
  """
  @spec contract(String.t(), :file | :folder, [String.t()]) ::
          {String.t(), [String.t()]} | nil
  def contract(path, form, globs) do
    path = Pattern.file_path(path)
    segments = path |> String.trim_trailing("/") |> String.split("/", trim: true)

    cond do
      not Enum.any?(segments, &constant_segment?/1) ->
        nil

      form == :folder ->
        {String.trim_trailing(path, "/") <> "/", Enum.map(globs, &Pattern.file_path/1)}

      String.ends_with?(path, "/") ->
        {path, []}

      wildcard?(List.last(segments)) ->
        {folder, [name]} = Enum.split(segments, -1)
        {rebuild(path, folder), [name]}

      true ->
        {path, []}
    end
  end

  # The folder of a path whose segments are `folder`, keeping its root.
  defp rebuild(path, folder) do
    root = if String.starts_with?(path, "/"), do: "/", else: ""
    root <> Enum.join(folder, "/") <> "/"
  end

  defp constant_segment?(segment), do: segment not in ["", "**", ".."] and not wildcard?(segment)

  defp wildcard?(segment), do: String.contains?(segment, ["{}", "*", "?", "${"])

  @doc """
  The `dataset` element of a file contract of an artifact, with its file
  name patterns and the configuration keys its address was resolved from
  (`resolved_from`).
  """
  @spec dataset(Element.t(), String.t(), [String.t()], [source()]) :: Element.t()
  def dataset(artifact, address, patterns, sources),
    do: element("dataset", "data", artifact, address, patterns, sources)

  @doc """
  The `trigger` element of files arriving at a file contract of an
  artifact (a folder, with the patterns of the files that start code),
  like `dataset/4`.
  """
  @spec trigger(Element.t(), String.t(), [String.t()], [source()]) :: Element.t()
  def trigger(artifact, address, patterns, sources),
    do: element("trigger", "trigger", artifact, address, patterns, sources)

  defp element(type, concept, artifact, address, patterns, sources) do
    patterns = patterns |> Enum.sort() |> Enum.dedup()

    resolved_from =
      sources
      |> Enum.map(
        &%{"part" => "address", "key" => &1.key, "file" => &1.file, "profile" => &1.profile}
      )
      |> Enum.uniq()
      |> Enum.sort_by(&{&1["key"], &1["file"], &1["profile"]})

    file =
      if patterns == [],
        do: %{"path" => address},
        else: %{"path" => address, "patterns" => patterns}

    attributes =
      %{"contract" => Contract.attribute(concept, "file", nil, address), "file" => file}
      |> then(&if(resolved_from == [], do: &1, else: Map.put(&1, "resolved_from", resolved_from)))

    Element.new(type, artifact.source, Contract.key("file", nil, address),
      name: address,
      parent: artifact.id,
      layers: ["files"],
      attributes: attributes
    )
  end

  @doc """
  The media type of a file by the extension of its path, in any case, or
  nil for an extension without one.

      iex> SdmapFiles.media_type("app/index.HTML")
      "text/html"
      iex> SdmapFiles.media_type("rates/eur.csv")
      nil
  """
  @spec media_type(String.t()) :: String.t() | nil
  def media_type(path), do: @media_types[path |> Path.extname() |> String.downcase()]

  @doc """
  The resource files of an artifact in its classpath (those of its web
  application, whose keys start with `/`, are not), by name.
  """
  @spec resource_files([Element.t()], Element.t()) :: %{String.t() => String.t()}
  def resource_files(elements, artifact) do
    for e <- elements,
        e.type == "resource_file",
        e.parent == artifact.id,
        not String.starts_with?(e.key, "/"),
        into: %{},
        do: {e.key, e.id}
  end

  @doc """
  The ids of the resource files (from `resource_files/2`) that a name in
  the classpath reads, sorted by name, or `:unresolved` if no segment of
  the name is free of wildcards. The name may hold `**`, `*`, `?` and
  `{}`. A name relative to `package` is looked up there first, and else
  in any package.

      iex> files = %{"rates/eur.csv" => "e", "rates/usd.csv" => "u", "io/sdmap/a/x.json" => "x"}
      iex> SdmapFiles.resources(files, "rates/*.csv", nil)
      {:ok, ["e", "u"]}
      iex> SdmapFiles.resources(files, "x.json", "io/sdmap/b")
      {:ok, ["x"]}
      iex> SdmapFiles.resources(files, "{}", nil)
      :unresolved
  """
  @spec resources(%{String.t() => String.t()}, String.t(), String.t() | nil) ::
          {:ok, [String.t()]} | :unresolved
  def resources(files, name, package) do
    segments = String.split(name, "/", trim: true)

    cond do
      not Enum.any?(segments, &constant_segment?/1) ->
        :unresolved

      package in [nil, ""] ->
        {:ok, matching(files, name, false)}

      true ->
        case matching(files, package <> "/" <> name, false) do
          [] -> {:ok, matching(files, name, true)}
          ids -> {:ok, ids}
        end
    end
  end

  # The resource files whose names match `name`; with `anywhere?` also
  # below any folder.
  defp matching(files, name, anywhere?) do
    body =
      ~r/\*\*\/?|\*|\?|\{\}/
      |> Regex.split(name, include_captures: true)
      |> Enum.map_join(fn
        "**/" -> "(?:.*/)?"
        "**" -> ".*"
        "*" -> "[^/]*"
        "{}" -> "[^/]*"
        "?" -> "[^/]"
        literal -> Regex.escape(literal)
      end)

    regex = Regex.compile!("^" <> if(anywhere?, do: "(?:.*/)?", else: "") <> body <> "$")

    for {key, id} <- Enum.sort(files), Regex.match?(regex, key), do: id
  end

  @doc """
  The attributes of a `reads` or `writes` link found in code:
  `heuristic: true` and the source `lines` of the calls, if known.

      iex> SdmapFiles.link_attributes([12, nil, 7, 12])
      %{"heuristic" => true, "lines" => [7, 12]}
  """
  @spec link_attributes([pos_integer() | nil]) :: map()
  def link_attributes(lines) do
    lines = lines |> Enum.filter(&is_integer/1) |> Enum.sort() |> Enum.dedup()
    if lines == [], do: %{"heuristic" => true}, else: %{"heuristic" => true, "lines" => lines}
  end
end
