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
  stored in it), and a path that the method gets as a parameter is looked
  up in its callers (the `jar` analyzer's `calls` links), up to
  `SdmapJavaArchive.Addresses.default_trace_depth/0` levels, one path per
  caller. Placeholders `${…}` are resolved with the application's
  configuration (`SdmapSpringConfig.Values`), one path per distinct value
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
  `heuristic: true` and the source `lines` of the calls. A path without
  any segment free of wildcards (such as one only passed in from outside)
  gives no contract but the warning `unresolved_file_path`.

  A path with the prefix `file:` is a file as above. A resource in the
  classpath (`Class.getResourceAsStream`, `ClassLoader.getResource`, or a
  path with the prefix `classpath:`, such as one that Spring's
  `ResourceUtils.getFile` reads) is no contract of its own: the method
  `reads` the `resource_file` that the `spring` analyzer found for it, if
  that analyzer ran first, with `heuristic: true` and the `lines`
  (`SdmapFiles.resources/3`). Its name may hold wildcards, and then it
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

  alias SdmapJavaArchive.{Addresses, ClassFile, Zip}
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
  def analyze(input) do
    by_id = Map.new(input.elements, &{&1.id, &1})

    callers =
      input.links |> Enum.filter(&(&1.type == "calls")) |> Enum.group_by(& &1.to, & &1.from)

    jars = for source <- input.sources, source.type == "jar", do: source.id

    results =
      for artifact <-
            input.elements
            |> Enum.filter(&(&1.type == "artifact" and &1.source in jars))
            |> Enum.sort_by(& &1.id),
          do: analyze_artifact(artifact, input, by_id, callers)

    {:ok,
     %Contribution{
       elements: results |> Enum.flat_map(& &1.elements) |> Enum.uniq_by(& &1.id),
       links: results |> Enum.flat_map(& &1.links) |> Enum.uniq_by(&Link.sort_key/1),
       diagnostics: Enum.flat_map(results, & &1.diagnostics)
     }}
  end

  ## Which methods

  # Calls and constructor calls (`create`) in the control flow.
  @call_kinds ["call", "create"]
  @prefixes for {class, name} <- Apis.targets(), do: "#{class}##{name}("

  defp calls_files?(%Element{type: "function"} = method), do: call_nodes(method) != []
  defp calls_files?(_), do: false

  defp call_nodes(method) do
    case method.attributes["control_flow"] do
      %{"nodes" => nodes} when is_list(nodes) ->
        for %{"kind" => kind, "method" => key} = node <- nodes,
            kind in @call_kinds,
            is_binary(key),
            String.starts_with?(key, @prefixes),
            do: node

      _ ->
        []
    end
  end

  ## One artifact

  defp analyze_artifact(artifact, input, by_id, callers) do
    loc = %{"source" => artifact.source, "item" => "artifact"}

    with prefix when is_binary(prefix) <- classpath_root(artifact),
         {:ok, bytes} <- input.read.(artifact.source, "artifact"),
         {:ok, entries, _problems} <- Zip.entries(bytes) do
      archive = %{
        bytes: bytes,
        entries: Map.new(entries, &{&1.name, &1}),
        prefix: prefix,
        artifact: artifact,
        by_id: by_id,
        callers: callers,
        values: Values.read(config_files(bytes, entries, prefix)),
        classes: own_classes(input.elements, artifact),
        resources: SdmapFiles.resource_files(input.elements, artifact),
        scheduled: scheduled(input, by_id),
        known: MapSet.new(input.elements, & &1.id)
      }

      archive
      |> uses()
      |> contribution(archive, loc)
    else
      nil -> empty()
      {:error, reason} -> %{empty() | diagnostics: [broken(reason, loc)]}
    end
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

  # The methods that a schedule starts (the `spring` analyzer's `handles`
  # links to `schedule` triggers).
  defp scheduled(input, by_id) do
    for l <- input.links,
        l.type == "handles",
        match?(%{attributes: %{"contract" => %{"technology" => "schedule"}}}, by_id[l.to]),
        into: MapSet.new(),
        do: l.from
  end

  @doc """
  Where the artifact's own classes and resources start: `""`, the folder
  of a Spring Boot JAR or a WAR, or `nil` for an EAR.
  """
  @spec classpath_root(Element.t()) :: String.t() | nil
  def classpath_root(artifact) do
    case artifact.attributes["layout"] do
      "spring-boot" -> "BOOT-INF/classes/"
      "war" -> "WEB-INF/classes/"
      "ear" -> nil
      _ -> ""
    end
  end

  @doc """
  The configuration files of a Spring application in the classpath, as
  `SdmapSpringConfig.Values.read/1` takes them.
  """
  @spec config_files(binary(), [Zip.entry()], String.t()) :: [
          %{path: String.t(), entry: String.t(), content: binary()}
        ]
  def config_files(bytes, entries, prefix) do
    for e <- entries,
        String.starts_with?(e.name, prefix),
        path = String.replace_prefix(e.name, prefix, ""),
        SdmapSpringConfig.config_file(path) != :error,
        {:ok, content} <- [Zip.read(bytes, e)],
        do: %{path: path, entry: e.name, content: content}
  end

  defp class_bytes(archive, class_key) do
    case archive.entries[archive.prefix <> String.replace(class_key, ".", "/") <> ".class"] do
      nil -> :error
      entry -> Zip.read(archive.bytes, entry)
    end
  end

  ## Uses of paths

  # Every use of a path in the artifact's methods: the method, the line,
  # how it is used, and its paths (or :unresolved).
  defp uses(archive) do
    for {key, %{methods: methods}} <- Enum.sort(archive.classes),
        Enum.any?(methods, fn {_, m} -> call_nodes(m) != [] end),
        {:ok, bytes} <- [class_bytes(archive, key)],
        {:ok, parsed} <- [ClassFile.parse(bytes, addresses: Apis.targets())],
        m <- parsed.methods,
        method = methods["#{key}##{m.name}#{m.descriptor}"],
        method != nil,
        fields = call_fields(m),
        site <- m.addresses,
        use <- site_uses(site, fields),
        value = value_of(site, use.where),
        value != nil,
        traced <- Addresses.trace(method, value, &callers(archive, &1, &2)),
        access <- accesses(archive, method, use),
        do: %{
          method: method,
          line: call_line(method, site),
          access: access,
          paths: paths(archive, key, traced, use.form, site)
        }
  end

  # A folder that a scheduled method lists is also where files arrive that
  # start it.
  defp accesses(archive, method, %{access: :read, form: {:folder, _}}) do
    if MapSet.member?(archive.scheduled, method.id), do: [:read, :trigger], else: [:read]
  end

  defp accesses(_archive, _method, use), do: [use.access]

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

  defp call_line(method, %{call: {class, name, descriptor}, occurrence: occurrence}) do
    key = "#{class}##{name}#{descriptor}"

    case method.attributes["control_flow"] do
      %{"nodes" => nodes} when is_list(nodes) ->
        nodes
        |> Enum.filter(&match?(%{"kind" => kind, "method" => ^key} when kind in @call_kinds, &1))
        |> Enum.at(occurrence)
        |> case do
          %{"line" => line} when is_integer(line) and line > 0 -> line
          _ -> nil
        end

      _ ->
        nil
    end
  end

  # What a traced value stands for, per distinct resolved value: a file
  # contract {address, patterns, sources}, the resource files it reads
  # {:resources, ids}, :unresolved if no part is known, or :skip for a
  # location elsewhere (such as `https:`).
  defp paths(archive, class_key, value, form, site) do
    text = Addresses.render(value, &field_text(archive, class_key, &1))

    archive.values
    |> resolve(text)
    |> Enum.map(fn {resolved, sources} ->
      case SdmapFiles.location(resolved, default(form, class_key)) do
        {:file, path} -> file(path, form, site, sources)
        {:classpath, name, package} -> resources(archive, name, package)
        :other -> :skip
      end
    end)
  end

  defp default({:classpath, :class}, class_key) do
    {:classpath, class_key |> String.split(".") |> Enum.drop(-1) |> Enum.join("/")}
  end

  defp default({:classpath, :loader}, _class_key), do: :classpath
  defp default(_form, _class_key), do: :file

  defp file(path, form, site, sources) do
    contract =
      case form do
        {:folder, glob} -> SdmapFiles.contract(path, :folder, glob_patterns(site, glob))
        _ -> SdmapFiles.contract(path, :file, [])
      end

    case contract do
      nil -> :unresolved
      {address, patterns} -> {address, patterns, sources}
    end
  end

  defp resources(archive, name, package) do
    case SdmapFiles.resources(archive.resources, name, package) do
      {:ok, ids} -> {:resources, ids}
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

  ## Callers and fields

  # For Addresses.trace/4: each method calling `method` with the value it
  # passes as the parameter at `index`.
  defp callers(archive, method, index) do
    [class_key, signature] = String.split(method.key, "#", parts: 2)
    [name, rest] = String.split(signature, "(", parts: 2)
    descriptor = "(" <> rest

    for caller_id <- archive.callers |> Map.get(method.id, []) |> Enum.uniq() |> Enum.sort(),
        caller = archive.by_id[caller_id],
        caller != nil and caller.type == "function",
        class = archive.by_id[caller.parent],
        class != nil,
        {:ok, bytes} <- [class_bytes(archive, class.key)],
        {:ok, parsed} <- [ClassFile.parse(bytes, addresses: [{class_key, name}])],
        m <- parsed.methods,
        "#{class.key}##{m.name}#{m.descriptor}" == caller.key,
        %{call: {_, ^name, ^descriptor}, arguments: args} <- m.addresses,
        value = Enum.at(args, index),
        value != nil,
        do: {caller, value}
  end

  # A field or property as text: the `@Value` expression on it, or on the
  # constructor parameter that is stored in it, or its key in a
  # `@ConfigurationProperties` class; nil if none.
  defp field_text(archive, _class_key, {owner, name, _descriptor}) do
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
        {:resources, ids} <- use.paths,
        id <- ids,
        do: {id, use}
      )
      |> Enum.group_by(fn {id, use} -> {use.method.id, id} end, &elem(&1, 1))
      |> Enum.sort()
      |> Enum.map(fn {{method_id, id}, rs} ->
        Link.new("reads_resource", method_id, id, link_attributes(rs))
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

  defp link_attributes(uses), do: SdmapFiles.link_attributes(Enum.map(uses, & &1.line))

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
    |> Enum.uniq_by(&{&1.method.id, &1.line})
    |> Enum.sort_by(&{&1.method.key, &1.line || 0})
    |> Enum.map(fn u ->
      at = if u.line, do: " (line #{u.line})", else: ""

      Diagnostic.warning(
        :unresolved_file_path,
        "#{u.method.key}#{at}: the path of a file access has no constant part, so the file is not known",
        Map.put(loc, "element", u.method.id)
      )
    end)
  end
end
