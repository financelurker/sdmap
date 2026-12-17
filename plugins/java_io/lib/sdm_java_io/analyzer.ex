# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJavaIo.Analyzer do
  @moduledoc """
  Analyzer `java_io`: the files and folders that the code of each artifact
  the `jar` analyzer found reads and writes through the JDK
  (`SdmJavaIo.Apis`).

  For each call of such a method in the artifact's own classes, the path
  is read from the bytecode with `SdmJavaArchive.Addresses`: constant
  parts stay, a value the code computes at run time becomes `{}`, a field
  stands for its `@Value` expression (or that of the constructor parameter
  stored in it), and a path that the method gets as a parameter is looked
  up in its callers (the `jar` analyzer's `calls` links), up to
  `SdmJavaArchive.Addresses.default_trace_depth/0` levels, one path per
  caller. Placeholders `${…}` are resolved with the application's
  configuration (`SdmSpringConfig.Values`), one path per distinct value
  over the profiles, recorded in `resolved_from`; a placeholder that
  cannot be resolved stays as written. Nothing is executed.

  The path, in its canonical form (`SdmSpec.Pattern.file_path/1`), gives
  a `dataset` of the technology `file` with the namespace `null`, as the
  specification's technology `file` defines it:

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
  """

  @behaviour SdmSdk.Analyzer

  alias SdmJavaArchive.{Addresses, ClassFile, Zip}
  alias SdmJavaIo.Apis
  alias SdmSdk.{Analyzer.Contribution, Diagnostic, Element, Link}
  alias SdmSpec.{Contract, Pattern}
  alias SdmSpringConfig.Values

  @value "org.springframework.beans.factory.annotation.Value"

  @impl true
  def type, do: "java_io"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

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

    results =
      for artifact <-
            input.elements |> Enum.filter(&(&1.type == "artifact")) |> Enum.sort_by(& &1.id),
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

  defp calls_files?(%Element{type: "method"} = method), do: call_nodes(method) != []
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
        classes: own_classes(input.elements, artifact)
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

  # The artifact's own classes by key, each with its methods by key.
  defp own_classes(elements, artifact) do
    classes =
      for e <- elements,
          e.type == "class",
          e.source == artifact.source,
          not Map.has_key?(e.attributes, "origin"),
          into: %{},
          do: {e.id, e}

    methods =
      elements
      |> Enum.filter(&(&1.type == "method" and Map.has_key?(classes, &1.parent)))
      |> Enum.group_by(& &1.parent)

    Map.new(classes, fn {id, c} ->
      {c.key, %{class: c, methods: Map.new(Map.get(methods, id, []), &{&1.key, &1})}}
    end)
  end

  defp classpath_root(artifact) do
    case artifact.attributes["layout"] do
      "spring-boot" -> "BOOT-INF/classes/"
      "war" -> "WEB-INF/classes/"
      "ear" -> nil
      _ -> ""
    end
  end

  defp config_files(bytes, entries, prefix) do
    for e <- entries,
        String.starts_with?(e.name, prefix),
        path = String.replace_prefix(e.name, prefix, ""),
        SdmSpringConfig.config_file(path) != :error,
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
        do: %{
          method: method,
          line: call_line(method, site),
          access: use.access,
          paths: paths(archive, key, traced, use.form, site)
        }
  end

  # The static fields loaded for each call of a target, by call and
  # occurrence.
  defp call_fields(m) do
    for site <- ClassFile.call_sites(m, Apis.targets()),
        into: %{},
        do: {{site.call, site.occurrence}, site.fields}
  end

  defp site_uses(%{call: {class, name, descriptor}} = site, fields) do
    types =
      case SdmJavaArchive.Descriptor.method(descriptor) do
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

  # The contracts a traced value stands for: {address, patterns, sources}
  # per distinct resolved value, or :unresolved.
  defp paths(archive, class_key, value, form, site) do
    text = Addresses.render(value, &field_text(archive, class_key, &1))

    archive.values
    |> resolve(text)
    |> Enum.map(fn {resolved, sources} ->
      case contract(Pattern.file_path(resolved), form, site) do
        nil -> :unresolved
        {address, patterns} -> {address, patterns, sources}
      end
    end)
  end

  defp resolve(values, text) do
    case Values.resolve(values, text) do
      {:ok, candidates} -> Enum.map(candidates, &{&1.value, &1.sources})
      {:error, _reason} -> [{text, []}]
    end
  end

  # The address and file name patterns of a canonical path, or nil if no
  # segment is free of wildcards.
  defp contract(path, form, site) do
    segments = path |> String.trim_trailing("/") |> String.split("/", trim: true)

    cond do
      not Enum.any?(segments, &constant_segment?/1) ->
        nil

      match?({:folder, _}, form) ->
        {:folder, glob} = form
        {String.trim_trailing(path, "/") <> "/", glob_patterns(site, glob)}

      String.ends_with?(path, "/") ->
        {path, []}

      wildcard?(List.last(segments)) ->
        {folder, [name]} = Enum.split(segments, -1)
        {rebuild(path, folder), [name]}

      true ->
        {path, []}
    end
  end

  defp glob_patterns(_site, nil), do: []

  defp glob_patterns(site, index) do
    case Enum.at(site.arguments, index) do
      [{:text, glob}] -> [Pattern.file_path(glob)]
      _ -> []
    end
  end

  # The folder of a path whose segments are `folder`, keeping its root.
  defp rebuild(path, folder) do
    root = if String.starts_with?(path, "/"), do: "/", else: ""
    root <> Enum.join(folder, "/") <> "/"
  end

  defp constant_segment?(segment), do: segment not in ["", "**", ".."] and not wildcard?(segment)

  defp wildcard?(segment), do: String.contains?(segment, ["{}", "*", "?", "${"])

  ## Callers and fields

  # For Addresses.trace/4: each method calling `method` with the value it
  # passes as the parameter at `index`.
  defp callers(archive, method, index) do
    [class_key, signature] = String.split(method.key, "#", parts: 2)
    [name, rest] = String.split(signature, "(", parts: 2)
    descriptor = "(" <> rest

    for caller_id <- archive.callers |> Map.get(method.id, []) |> Enum.uniq() |> Enum.sort(),
        caller = archive.by_id[caller_id],
        caller != nil and caller.type == "method",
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

  # A field as text: the `@Value` expression on it, or on the constructor
  # parameter that is stored in it; nil if neither.
  defp field_text(archive, _class_key, {owner, name, _descriptor}) do
    with %{class: class, methods: methods} <- archive.classes[owner] do
      field_value(class, name) || parameter_value(archive, class, methods, name)
    end
  end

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
        {paths, missing} = Enum.split_with(use.paths, &is_tuple/1)

        ok =
          for({a, p, s} <- paths, do: Map.merge(use, %{address: a, patterns: p, sources: s})) ++
            ok

        bad = if missing != [], do: [use | bad], else: bad
        {ok, bad}
      end)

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
      elements: Enum.map(datasets, &elem(&1, 0)),
      links: links,
      diagnostics: warnings(unresolved, loc)
    }
  end

  defp link_type(:read), do: "reads"
  defp link_type(:write), do: "writes"

  defp link_attributes(uses) do
    lines =
      uses |> Enum.map(& &1.line) |> Enum.filter(&is_integer/1) |> Enum.sort() |> Enum.dedup()

    if lines == [], do: %{"heuristic" => true}, else: %{"heuristic" => true, "lines" => lines}
  end

  defp dataset(artifact, address, group) do
    patterns = group |> Enum.flat_map(& &1.patterns) |> Enum.sort() |> Enum.dedup()

    resolved_from =
      group
      |> Enum.flat_map(& &1.sources)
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
      %{"contract" => Contract.attribute("data", "file", nil, address), "file" => file}
      |> then(&if(resolved_from == [], do: &1, else: Map.put(&1, "resolved_from", resolved_from)))

    element =
      Element.new("dataset", artifact.source, Contract.key("file", nil, address),
        name: address,
        parent: artifact.id,
        layers: ["files"],
        attributes: attributes
      )

    {element, group}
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
