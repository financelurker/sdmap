# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJpa.OrmXml do
  @moduledoc """
  What JPA's XML mapping files say about lifecycle callbacks: the default
  entity listeners and, per entity or mapped super class, its listeners,
  its exclusions and its callback methods.

  The files are `META-INF/orm.xml` and the `<mapping-file>`s that
  `META-INF/persistence.xml` names, below the artifact's classpath root,
  in that order, each once. They are untrusted and read with `SdmapXml`
  (no entities, no external DTDs, limits); a file larger than 4 MiB or
  one that cannot be read gives the warning `mapping_file_unreadable` and
  is left out.

  From `<entity-mappings>`:

    * `<persistence-unit-metadata><persistence-unit-defaults>
      <entity-listeners>`: the default listeners, in their order;
    * `<entity>` and `<mapped-superclass>` by `class`: `<entity-listeners>`,
      which replaces the class's `@EntityListeners`;
      `<exclude-default-listeners/>` and `<exclude-superclass-listeners/>`,
      as the annotations; and callback methods (`<pre-persist
      method-name="…"/>` …), as if annotated.

  An `<entity-listener class="…">` may name its callback methods the same
  way. A class name without a package takes the `<package>` of its file.
  A class that several files describe keeps what the first says.
  """

  alias SdmapSdk.Diagnostic

  @max_bytes 4 * 1024 * 1024

  @events %{
    "pre-persist" => "PrePersist",
    "post-persist" => "PostPersist",
    "pre-update" => "PreUpdate",
    "post-update" => "PostUpdate",
    "pre-remove" => "PreRemove",
    "post-remove" => "PostRemove",
    "post-load" => "PostLoad"
  }

  @typedoc """
  A listener: its class name and the callbacks its XML names, as method
  name and the simple name of the callback annotation (`PrePersist`).
  """
  @type listener :: %{class: String.t(), callbacks: [{String.t(), String.t()}]}

  @typedoc """
  What the files say about a class: its listeners (`nil` where they do
  not replace the annotations), its exclusions and its callbacks.
  """
  @type class_info :: %{
          listeners: [listener()] | nil,
          exclude_default: boolean(),
          exclude_superclass: boolean(),
          callbacks: [{String.t(), String.t()}]
        }

  @typedoc "Default listeners and what the files say per class name."
  @type t :: %{defaults: [listener()], classes: %{String.t() => class_info()}}

  @doc "Nothing: no mapping file."
  @spec empty() :: t()
  def empty, do: %{defaults: [], classes: %{}}

  @doc """
  The paths, below the classpath root, of the mapping files to read:
  `META-INF/orm.xml` and the `<mapping-file>`s of
  `META-INF/persistence.xml` (`persistence`, its content, or `nil`).
  """
  @spec paths(binary() | nil) :: [String.t()]
  def paths(nil), do: ["META-INF/orm.xml"]

  def paths(persistence) do
    named =
      case parse(persistence) do
        {:ok, root} ->
          for unit <- SdmapXml.children(root, "persistence-unit"),
              file <- SdmapXml.children(unit, "mapping-file"),
              path = file.text |> String.trim() |> String.trim_leading("/"),
              path != "",
              do: path

        {:error, _} ->
          []
      end

    Enum.uniq(["META-INF/orm.xml" | named])
  end

  @typedoc "A mapping file: its name in the archive, that of the `source`, and its content."
  @type file :: %{source: String.t(), entry: String.t(), content: binary()}

  @doc "Where a diagnostic about a file points to."
  @spec location(%{:source => String.t(), :entry => String.t(), optional(atom()) => term()}) ::
          map()
  def location(%{source: source, entry: entry}),
    do: %{"source" => source, "item" => "artifact", "entry" => entry}

  @doc """
  Reads the mapping files, in the order of `paths/1`, into what they say, with
  a warning for each that cannot be read.
  """
  @spec read([file()]) :: {t(), [Diagnostic.t()]}
  def read(files) do
    Enum.reduce(files, {empty(), []}, fn file, {acc, diagnostics} ->
      case parse(file.content) do
        {:ok, %{name: "entity-mappings"} = root} ->
          {merge(acc, mappings(root)), diagnostics}

        {:ok, _other} ->
          {acc, diagnostics}

        {:error, reason} ->
          warning =
            Diagnostic.warning(
              :mapping_file_unreadable,
              "the JPA mapping file #{file.entry} cannot be read (#{reason})",
              location(file)
            )

          {acc, diagnostics ++ [warning]}
      end
    end)
  end

  defp parse(bytes) when byte_size(bytes) > @max_bytes, do: {:error, :too_large}
  defp parse(bytes), do: SdmapXml.parse(bytes)

  defp merge(acc, found) do
    %{
      defaults: if(acc.defaults == [], do: found.defaults, else: acc.defaults),
      classes: Map.merge(found.classes, acc.classes)
    }
  end

  defp mappings(root) do
    package = SdmapXml.child_text(root, "package")

    defaults =
      for meta <- SdmapXml.children(root, "persistence-unit-metadata"),
          unit <- SdmapXml.children(meta, "persistence-unit-defaults"),
          list <- SdmapXml.children(unit, "entity-listeners"),
          l <- listeners(list, package),
          do: l

    classes =
      for element <-
            SdmapXml.children(root, "entity") ++ SdmapXml.children(root, "mapped-superclass"),
          class = qualified(element.attrs["class"], package),
          class != nil,
          reduce: %{} do
        acc -> Map.put_new(acc, class, class_info(element, package))
      end

    %{defaults: defaults, classes: classes}
  end

  defp class_info(element, package) do
    listeners =
      case SdmapXml.children(element, "entity-listeners") do
        [list | _] -> listeners(list, package)
        [] -> nil
      end

    %{
      listeners: listeners,
      exclude_default: SdmapXml.children(element, "exclude-default-listeners") != [],
      exclude_superclass: SdmapXml.children(element, "exclude-superclass-listeners") != [],
      callbacks: callbacks(element)
    }
  end

  defp listeners(list, package) do
    for l <- SdmapXml.children(list, "entity-listener"),
        class = qualified(l.attrs["class"], package),
        class != nil,
        do: %{class: class, callbacks: callbacks(l)}
  end

  defp callbacks(element) do
    for child <- element.children,
        simple = @events[child.name],
        simple != nil,
        name = String.trim(child.attrs["method-name"] || ""),
        name != "",
        do: {name, simple}
  end

  defp qualified(nil, _package), do: nil

  defp qualified(class, package) do
    case String.trim(class) do
      "" ->
        nil

      name ->
        if String.contains?(name, ".") or package in [nil, ""],
          do: name,
          else: String.trim(package) <> "." <> name
    end
  end
end
