# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo.Analyzer do
  @moduledoc """
  Analyzer `java_io`: the files and folders that the code of each artifact
  the `jar` analyzer found reads and writes through the JDK
  (`SdmapJavaIo.Apis`).

  For each call of such a method in the artifact's own classes, the path
  is read from the bytecode with `SdmapJavaArchive.Addresses`: constant
  parts stay, a value the code computes at run time becomes `{}`, a field
  stands for its `@Value` expression (or that of the constructor parameter
  stored in it), and a path that comes from a branch, another method, a
  field or a collection is followed there (`SdmapJavaFlow.Texts`), one
  path per way. Placeholders `${…}` are resolved with the application's
  configuration (for a JAR that applications bundle, theirs:
  `SdmapSpringConfig.Values.applications/4`), one path per distinct value
  over the profiles, recorded in `resolved_from`; a placeholder that
  cannot be resolved stays as written. Nothing is executed.

  The path, in its canonical form (`SdmapSpec.Pattern.file_path/1`), gives
  a `dataset` of the technology `file` with the namespace `null`, as the
  specification's technology `file` defines it (`SdmapFiles.contract/3`):

    * a path whose file name is fixed is the contract, such as
      `/var/reports/daily.txt`;
    * a path whose file name varies stands for its folder, with the file
      name as one of its `file.patterns`, such as `/out/orders/` with
      `{}.csv`;
    * a folder the code lists is the folder, with the glob of
      `Files.newDirectoryStream` as its pattern, if any.

  The methods link to it with `reads` or `writes`, with
  the source `lines` of the calls. A path without
  any segment free of wildcards (such as one only passed in from outside)
  gives no contract but the warning `unresolved_file_path`.

  A path with the prefix `file:` is a file as above. A resource in the
  classpath (`Class.getResourceAsStream`, `ClassLoader.getResource`, or a
  path with the prefix `classpath:`, such as one that Spring's
  `ResourceUtils.getFile` reads) is no contract of its own: the method
  `reads` the `resource_file` that the `spring` analyzer found for it, if
  that analyzer ran first, with the `lines`
  (`SdmapFiles.resources/3`) and `heuristic: true` where it is not sure that it
  is that file. Its name may hold wildcards, and then it
  reads each resource file that matches. A name that `Class.getResource`
  reads relative to a class is looked up in the package of the calling
  class, and else in any package. Other locations (`https:`, `jar:`) are
  left out. A dataset that an earlier analyzer (`spring`) already added
  is linked to, not added again.

  Files arriving in a folder start code: a method that registers a folder
  with a `WatchService` for `ENTRY_CREATE` or `ENTRY_MODIFY`, and a method
  that a schedule starts (the `spring` analyzer's `handles` link to a
  `schedule` trigger) and that lists a folder, `handles` a `trigger` of
  the technology `file` for that folder, with `heuristic: true`. Its
  address is the folder, as for a dataset, so that a file one system
  writes there continues the chain to the code it starts.

  Besides `@Value`, a field or getter (or a record's accessor) of a
  `@ConfigurationProperties` class stands for its key, such as
  `${app.export-dir}` for `getExportDir()` under the prefix `app`.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJavaArchive.{Addresses, ClassFile, Others, Zip}
  alias SdmapJavaFlow.{CallPlaces, Classes, Texts}
  alias SdmapJavaIo.Apis
  alias SdmapSdk.{Analyzer.Contribution, Diagnostic, Element, Link}
  alias SdmapSpringConfig.Values

  @value "org.springframework.beans.factory.annotation.Value"
  @configuration_properties "org.springframework.boot.context.properties.ConfigurationProperties"

  @impl true
  def type, do: "java_io"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides,
    do: [
      "dataset:file",
      "handles:file",
      "reads:file",
      "reads_resource",
      "trigger:file",
      "writes:file"
    ]

  @doc "Reads the resource files that a framework found, to link them."
  @impl true
  def reads,
    do: [
      "artifact",
      "calls",
      "unit",
      "dataset:file",
      "handles:file",
      "function",
      "library",
      "resource_file",
      "trigger:file"
    ]

  @doc "Applies if a method of the artifact calls one of the JDK's file methods."
  @impl true
  def applies?(input), do: Enum.any?(input.elements, &calls_files?/1)

  @impl true
  def validate_options(options) do
    errors =
      for key <- options |> Map.keys() |> Enum.sort(),
          do: {"/" <> key, "is not an option of the java_io analyzer"}

    if errors == [], do: :ok, else: {:error, errors}
  end

  @impl true
  def analyze(input),
    do: Others.with_reader(input.elements, input.read, &analyze(input, &1))

  defp analyze(input, others) do
    by_id = Map.new(input.elements, &{&1.id, &1})

    callers =
      input.links |> Enum.filter(&(&1.type == "calls")) |> Enum.group_by(& &1.to, & &1.from)

    jars = for source <- input.sources, source.type == "jar", do: source.id

    artifacts =
      input.elements
      |> Enum.filter(&(&1.type == "artifact" and &1.source in jars))
      |> Enum.sort_by(& &1.id)

    applications = Values.applications(artifacts, input.elements, input.read)

    results =
      for artifact <- artifacts do
        bundling = Map.get(applications, artifact.source, [])
        analyze_artifact(artifact, input, others, {by_id, callers}, bundling)
      end

    {:ok, merge(results)}
  end

  @doc "One contribution of those of several artifacts, each element and link once."
  @spec merge([%{elements: [Element.t()], links: [Link.t()], diagnostics: [Diagnostic.t()]}]) ::
          Contribution.t()
  def merge(results) do
    %Contribution{
      elements: results |> Enum.flat_map(& &1.elements) |> Enum.uniq_by(& &1.id),
      links: results |> Enum.flat_map(& &1.links) |> Enum.uniq_by(&Link.sort_key/1),
      diagnostics: Enum.flat_map(results, & &1.diagnostics)
    }
  end

  ## Which methods

  # Calls and constructor calls (`create`) in the control flow.
  @prefixes for {class, name} <- Apis.targets(), do: "#{class}##{name}("

  defp calls_files?(%Element{type: "function"} = method), do: call_nodes(method) != []
  defp calls_files?(_), do: false

  defp call_nodes(method) do
    case method.attributes["control_flow"] do
      %{"nodes" => nodes} when is_list(nodes) ->
        for %{"kind" => kind, "method" => key} = node <- nodes,
            kind in ["call", "create"],
            is_binary(key),
            String.starts_with?(key, @prefixes),
            do: node

      _ ->
        []
    end
  end

  ## One artifact

  defp analyze_artifact(artifact, input, others, {by_id, callers}, applications) do
    loc = %{"source" => artifact.source, "item" => "artifact"}

    classes = own_classes(input.elements, artifact)

    case archive(artifact, classes, by_id, input.read, others) do
      {:ok, archive} ->
        archive =
          Map.merge(archive, %{
            artifact: artifact,
            values:
              Values.read_archive(archive.bytes, archive.files, archive.prefix, applications),
            resources: SdmapFiles.resource_files(input.elements, artifact),
            scheduled: scheduled(input, by_id),
            known: MapSet.new(input.elements, & &1.id)
          })

        archive
        |> Map.put(:texts, texts(archive, callers, &(field_text(archive, &1) != nil)))
        |> uses()
        |> contribution(archive, loc)

      nil ->
        empty()

      {:error, reason} ->
        %{empty() | diagnostics: [broken(reason, loc)]}
    end
  end

  @doc """
  The JAR of an artifact as `texts/4` takes it, with its own `classes` and also with
  all `files` in it; `nil` for one without classes. `others` reads the classes of
  other JARs (`SdmapJavaArchive.Others`).
  """
  @spec archive(
          Element.t(),
          map(),
          map(),
          (String.t(), String.t() ->
             {:ok, binary()} | {:error, term()}),
          Others.reader()
        ) ::
          {:ok, map()} | {:error, term()} | nil
  def archive(artifact, classes, by_id, read, others) do
    with prefix when is_binary(prefix) <- Zip.classpath_root(artifact.attributes["layout"]),
         {:ok, bytes} <- read.(artifact.source, "artifact"),
         {:ok, files, _problems} <- Zip.entries(bytes) do
      {:ok,
       %{
         bytes: bytes,
         files: files,
         entries: Map.new(files, &{&1.name, &1}),
         prefix: prefix,
         by_id: by_id,
         classes: classes,
         source: artifact.source,
         others: others
       }}
    end
  end

  @doc """
  What follows the texts through the methods of an artifact: its own
  `classes`, the `entries` of its JAR (`bytes`) by name, with the `prefix` of
  its classes, and the elements of the map `by_id`. `known?` says whether the
  configuration names what a field holds, and `gives` what a call of a library
  gives (`t:SdmapJavaFlow.Texts.gives/0`).
  """
  @spec texts(
          map(),
          %{String.t() => [String.t()]},
          (Addresses.member() -> boolean()),
          Texts.gives()
        ) :: Texts.context()
  def texts(archive, callers, known?, gives \\ fn _call -> nil end) do
    classes = Map.values(archive.classes)
    read = Others.beside(archive.others, archive.source, &class_bytes(archive, &1.key))
    methods = Enum.flat_map(classes, &Map.values(&1.methods))

    classes
    |> Enum.map(& &1.class)
    |> Classes.index(methods)
    |> Texts.context(archive.by_id, callers, read, known?, %{}, gives)
  end

  defp empty, do: %{elements: [], links: [], diagnostics: []}

  defp broken(reason, loc),
    do: Diagnostic.error(:invalid_jar, "cannot read the JAR: #{inspect(reason)}", loc)

  @doc """
  The artifact's own classes (not those of its dependencies) among the
  `jar` analyzer's elements: the key of each class to the class and its
  methods by key.
  """
  @spec own_classes([Element.t()], Element.t()) :: %{
          String.t() => %{class: Element.t(), methods: %{String.t() => Element.t()}}
        }
  def own_classes(elements, artifact) do
    classes =
      for e <- elements,
          e.type == "unit",
          e.source == artifact.source,
          not Map.has_key?(e.attributes, "origin"),
          into: %{},
          do: {e.id, e}

    methods =
      elements
      |> Enum.filter(&(&1.type == "function" and Map.has_key?(classes, &1.parent)))
      |> Enum.group_by(& &1.parent)

    Map.new(classes, fn {id, c} ->
      {c.key, %{class: c, methods: Map.new(Map.get(methods, id, []), &{&1.key, &1})}}
    end)
  end

  @doc """
  The artifacts with classes that have a method for which `uses?` holds, each with
  these classes, sorted by key, and all its `own_classes/2`.
  """
  @spec using(map(), (Element.t() -> boolean())) :: [{Element.t(), list(), map()}]
  def using(input, uses?) do
    jars = for source <- input.sources, source.type == "jar", do: source.id

    for artifact <- Enum.sort_by(input.elements, & &1.id),
        artifact.type == "artifact" and artifact.source in jars,
        classes = own_classes(input.elements, artifact),
        using = for({_, %{methods: methods}} = class <- classes, any?(methods, uses?), do: class),
        using != [],
        do: {artifact, Enum.sort(using), classes}
  end

  defp any?(methods, uses?), do: Enum.any?(methods, fn {_, method} -> uses?.(method) end)

  # The methods that a schedule starts (the `spring` analyzer's `handles`
  # links to `schedule` triggers).
  defp scheduled(input, by_id) do
    for l <- input.links,
        l.type == "handles",
        match?(%{attributes: %{"contract" => %{"technology" => "schedule"}}}, by_id[l.to]),
        into: MapSet.new(),
        do: l.from
  end

  @doc "The class file of a class of the artifact, as `texts/3` takes it."
  @spec class_bytes(map(), String.t()) :: {:ok, binary()} | term()
  def class_bytes(archive, class_key) do
    case archive.entries[archive.prefix <> String.replace(class_key, ".", "/") <> ".class"] do
      nil -> :error
      entry -> Zip.read(archive.bytes, entry)
    end
  end

  ## Uses of paths

  # Every use of a path in the artifact's methods: the method, the line,
  # how it is used, and its paths (or :unresolved).
  defp uses(archive) do
    calls =
      for {key, %{methods: methods}} <- Enum.sort(archive.classes),
          Enum.any?(methods, fn {_, m} -> call_nodes(m) != [] end),
          {:ok, bytes} <- [class_bytes(archive, key)],
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: Apis.targets())],
          m <- parsed.methods,
          method = methods["#{key}##{m.name}#{m.descriptor}"],
          method != nil,
          fields = call_fields(m),
          site <- Texts.sites(archive.texts, method, m),
          use <- site_uses(site, fields),
          value = value_of(site, use.where),
          value != nil,
          at = method |> CallPlaces.read() |> CallPlaces.place(site),
          do: {{use.access, base(use.form, key), contract(use.form, site)}, {method, at, value}}

    read = &paths(archive, &1, &2)

    for {{_access, _base, contract}, place, at, {access, path}} <-
          Texts.placed(archive.texts, calls, read),
        access <- accesses(archive, place, access, contract),
        do: %{method: place, at: at, access: access, paths: [path]}
  end

  # A folder that a scheduled method lists is also where files arrive that
  # start it.
  defp accesses(archive, method, :read, {:folder, _patterns}) do
    if MapSet.member?(archive.scheduled, method.id), do: [:read, :trigger], else: [:read]
  end

  defp accesses(_archive, _method, access, _contract), do: [access]

  # The static fields loaded for each call of a target, by call and
  # occurrence.
  defp call_fields(m) do
    for site <- ClassFile.call_sites(m, Apis.targets()),
        into: %{},
        do: {{site.call, site.occurrence}, site.fields}
  end

  defp site_uses(%{call: {class, name, descriptor}} = site, fields) do
    types =
      case SdmapJavaArchive.Descriptor.method(descriptor) do
        {:ok, {params, _}} -> params
        :error -> []
      end

    info = %{
      constant: &constant(site, &1),
      fields: Map.get(fields, {site.call, site.occurrence}, [])
    }

    Apis.uses(class, name, types, info)
  end

  defp constant(site, index) do
    case Enum.at(site.arguments, index) do
      [{:text, text}] -> text
      _ -> nil
    end
  end

  defp value_of(site, {:arg, i}), do: Enum.at(site.arguments, i)
  defp value_of(site, :receiver), do: site.receiver

  # What a traced value stands for, per distinct resolved value: a file
  # contract {address, patterns, sources}, the resource files it reads
  # {:resources, ids}, :unresolved if no part is known, or :skip for a
  # location elsewhere (such as `https:`); each with the access.
  defp paths(archive, {access, base, contract}, value) do
    for {resolved, sources} <- resolve(archive.values, text(archive, value)) do
      case SdmapFiles.location(resolved, base) do
        {:file, path} -> {access, file(path, contract, sources)}
        {:classpath, name, package} -> {access, resources(archive, name, package)}
        :other -> {access, :skip}
      end
    end
  end

  @doc """
  A traced value as text, with `{}` for what the code computes and the `${…}`
  of settings as written; `archive` has the `classes` and `texts`.
  """
  @spec text(map(), [Addresses.part()]) :: String.t()
  def text(archive, value) do
    known = &Texts.once(archive.texts, {:field_text, &1}, fn -> field_text(archive, &1) end)
    Addresses.render(value, known)
  end

  defp base({:classpath, :class}, class_key) do
    {:classpath, class_key |> String.split(".") |> Enum.drop(-1) |> Enum.join("/")}
  end

  defp base({:classpath, :loader}, _class_key), do: :classpath
  defp base(_form, _class_key), do: :file

  defp contract({:folder, glob}, site), do: {:folder, glob_patterns(site, glob)}
  defp contract(_form, _site), do: {:file, []}

  defp file(path, {kind, patterns}, sources) do
    case SdmapFiles.contract(path, kind, patterns) do
      nil -> :unresolved
      {address, patterns} -> {address, patterns, sources}
    end
  end

  defp resources(archive, name, package) do
    case SdmapFiles.resources(archive.resources, name, package) do
      {:ok, ids, sure?} -> {:resources, {ids, sure?}}
      :unresolved -> :unresolved
    end
  end

  defp resolve(values, text) do
    case Values.resolve(values, text) do
      {:ok, candidates} -> Enum.map(candidates, &{&1.value, &1.sources})
      {:error, _reason} -> [{text, []}]
    end
  end

  defp glob_patterns(_site, nil), do: []

  defp glob_patterns(site, index) do
    case Enum.at(site.arguments, index) do
      [{:text, glob}] -> [glob]
      _ -> []
    end
  end

  ## Fields

  @doc """
  A field or property as text: the `@Value` expression on it, or on the
  constructor parameter that is stored in it, or its key in a
  `@ConfigurationProperties` class; nil if none.
  """
  @spec field_text(map(), Addresses.member()) :: String.t() | nil
  def field_text(archive, {owner, name, _descriptor}) do
    with %{class: class, methods: methods} <- archive.classes[owner] do
      field_value(class, name) || parameter_value(archive, class, methods, name) ||
        property_value(class, name)
    end
  end

  defp property_value(class, name) do
    prefix =
      Enum.find_value(Map.get(class.attributes, "annotations", []), fn
        %{"type" => @configuration_properties, "values" => values} ->
          text(values["prefix"]) || text(values["value"])

        _ ->
          nil
      end)

    field? =
      Enum.any?(Map.get(class.attributes, "fields", []), fn f ->
        f["name"] == name and "static" not in Map.get(f, "access", [])
      end)

    if prefix && field?, do: "${" <> SdmapSpringConfig.property_key(prefix, name) <> "}"
  end

  defp text(value) when is_binary(value) and value != "", do: value
  defp text(_value), do: nil

  defp field_value(class, name) do
    Enum.find_value(Map.get(class.attributes, "fields", []), fn f ->
      if f["name"] == name, do: value_of_annotations(f["annotations"] || [])
    end)
  end

  defp parameter_value(archive, class, methods, name) do
    with {:ok, bytes} <- class_bytes(archive, class.key),
         {:ok, parsed} <- ClassFile.parse(bytes, copies: true) do
      Enum.find_value(parsed.methods, &constructor_value(class, methods, &1, name))
    else
      _ -> nil
    end
  end

  defp constructor_value(class, methods, m, name) do
    with true <- m.name == "<init>",
         {index, ^name} <- List.keyfind(m.parameter_fields, name, 1),
         %{} = element <- methods["#{class.key}##{m.name}#{m.descriptor}"],
         annotations when is_list(annotations) <-
           Enum.at(Map.get(element.attributes, "parameter_annotations", []), index) do
      value_of_annotations(annotations)
    else
      _ -> nil
    end
  end

  defp value_of_annotations(annotations) do
    Enum.find_value(annotations, fn
      %{"type" => @value, "values" => %{"value" => v}} when is_binary(v) -> v
      _ -> nil
    end)
  end

  ## The contribution

  defp contribution(uses, archive, loc) do
    {resolved, unresolved} =
      Enum.reduce(uses, {[], []}, fn use, {ok, bad} ->
        ok =
          for({a, p, s} <- use.paths, do: Map.merge(use, %{address: a, patterns: p, sources: s})) ++
            ok

        bad = if :unresolved in use.paths, do: [use | bad], else: bad
        {ok, bad}
      end)

    # Resources in the classpath are only read.
    resource_links =
      for(
        use <- uses,
        use.access == :read,
        {:resources, {ids, sure?}} <- use.paths,
        id <- ids,
        do: {id, use, sure?}
      )
      |> Enum.group_by(fn {id, use, _} -> {use.method.id, id} end)
      |> Enum.sort()
      |> Enum.map(fn {{method_id, id}, found} ->
        attributes = link_attributes(Enum.map(found, &elem(&1, 1)))
        sure? = Enum.any?(found, &elem(&1, 2))
        guess = if sure?, do: %{}, else: %{"heuristic" => true}
        Link.new("reads_resource", method_id, id, Map.merge(attributes, guess))
      end)

    {triggered, resolved} = Enum.split_with(resolved, &(&1.access == :trigger))

    triggers =
      triggered
      |> Enum.group_by(& &1.address)
      |> Enum.sort()
      |> Enum.map(fn {address, group} -> trigger(archive.artifact, address, group) end)

    handles =
      for {element, group} <- triggers,
          method_id <- group |> Enum.map(& &1.method.id) |> Enum.uniq() |> Enum.sort(),
          do: Link.new("handles", method_id, element.id, %{"heuristic" => true})

    datasets =
      resolved
      |> Enum.group_by(& &1.address)
      |> Enum.sort()
      |> Enum.map(fn {address, group} -> dataset(archive.artifact, address, group) end)

    links =
      for {element, group} <- datasets,
          {{method_id, access}, rs} <-
            group |> Enum.group_by(&{&1.method.id, &1.access}) |> Enum.sort(),
          do: Link.new(link_type(access), method_id, element.id, link_attributes(rs))

    %{
      elements:
        for({e, _} <- datasets ++ triggers, not MapSet.member?(archive.known, e.id), do: e),
      links: links ++ resource_links ++ handles,
      diagnostics: warnings(unresolved, loc)
    }
  end

  defp link_type(:read), do: "reads"
  defp link_type(:write), do: "writes"

  defp link_attributes([%{method: method} | _] = uses),
    do: Texts.put_places(%{}, Enum.map(uses, & &1.at), method)

  defp dataset(artifact, address, group) do
    patterns = Enum.flat_map(group, & &1.patterns)
    sources = Enum.flat_map(group, & &1.sources)
    {SdmapFiles.dataset(artifact, address, patterns, sources), group}
  end

  defp trigger(artifact, address, group) do
    patterns = Enum.flat_map(group, & &1.patterns)
    sources = Enum.flat_map(group, & &1.sources)
    {SdmapFiles.trigger(artifact, address, patterns, sources), group}
  end

  defp warnings(unresolved, loc) do
    unresolved
    |> Enum.uniq_by(&{&1.method.id, elem(&1.at, 0)})
    |> Enum.sort_by(&{&1.method.key, elem(&1.at, 0) || 0})
    |> Enum.map(fn u ->
      line = elem(u.at, 0)
      at = if line, do: " (line #{line})", else: ""

      Diagnostic.warning(
        :unresolved_file_path,
        "#{u.method.key}#{at}: the path of a file access has no constant part, so the file is not known",
        Map.put(loc, "element", u.method.id)
      )
    end)
  end
end
