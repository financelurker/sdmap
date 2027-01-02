# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo.Analyzer do
  @moduledoc """
  Analyzer `java_io`: the files and folders that the code of each artifact
  the `jar` analyzer found reads and writes through the JDK
  (`SdmapJavaIo.Apis`). An application and the JARs that only it bundles are looked
  at as one (`applications/2`).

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

  alias SdmapJavaArchive.{Addresses, Applications, ClassFile, Others, Unreadable, Zip}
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
  def analyze(input), do: Unreadable.analyze(input, &analyzed/1)

  defp analyzed(input),
    do: Others.with_reader(input.elements, input.read, &analyze(input, &1))

  defp analyze(input, others) do
    by_id = Map.new(input.elements, &{&1.id, &1})
    shared = %{by_id: by_id, others: others, scheduled: scheduled(input, by_id)}

    callers =
      input.links |> Enum.filter(&(&1.type == "calls")) |> Enum.group_by(& &1.to, & &1.from)

    results =
      for app <- applications(input, &calls_files?/1),
          do: app |> Map.merge(shared) |> analyze_application(input, callers)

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

  ## One application

  defp analyze_application(%{artifact: artifact} = app, input, callers) do
    loc = %{"source" => artifact.source, "item" => "artifact"}

    case values(app, input) do
      {:ok, values} ->
        app = Map.merge(app, %{values: values, resources: resources(app)})

        app
        |> Map.put(:texts, texts(app, callers, &configured(app, &1)))
        |> uses()
        |> contribution(app, loc)
        |> settled(app)

      {:error, reason} ->
        problem = Diagnostic.error(:invalid_jar, "cannot read the JAR: #{inspect(reason)}", loc)
        %{elements: [], links: [], diagnostics: [problem]}
    end
  end

  # Of several files with one name the first on the classpath counts.
  defp resources(app) do
    for a <- Enum.reverse(app.group),
        file <- SdmapFiles.resource_files(app.elements, a),
        into: %{},
        do: file
  end

  @typedoc """
  An application with the JARs that only it bundles (`SdmapJavaArchive.Applications`):
  its `artifact`, all of them (`group`) and their `elements`, its own `classes` by key
  with their methods by key, those that are `using` what an analyzer looks for, sorted by
  key, the applications of the `SdmapSql.homes/2` (`homes`), and the configurations of
  those that bundle it (`bundling`).
  """
  @type application :: %{
          :artifact => Element.t(),
          :group => [Element.t(), ...],
          :elements => [Element.t()],
          :classes => %{String.t() => class()},
          :using => [{String.t(), class()}],
          :homes => [{Element.t(), String.t()}],
          :bundling => [Values.application()],
          optional(atom()) => term()
        }

  @type class :: %{class: Element.t(), methods: %{String.t() => Element.t()}}

  @doc "The applications of the `jar` sources with a class or method for which `uses?` holds."
  @spec applications(map(), (Element.t() -> boolean())) :: [application()]
  def applications(input, uses?) do
    jars = for source <- input.sources, source.type == "jar", do: source.id
    artifacts = for %{type: "artifact"} = e <- input.elements, e.source in jars, do: e
    homes = SdmapSql.homes_by_source(artifacts, input.elements)
    by_source = Enum.group_by(input.elements, & &1.source)

    hosts =
      for {source, homes} <- homes,
          hosts = for({%{source: host}, _} <- homes, host != source, do: {host, []}),
          hosts != [],
          into: %{},
          do: {source, hosts}

    found =
      for [artifact | _] = group <-
            artifacts |> Enum.sort_by(& &1.id) |> Applications.groups(hosts),
          classes = own_classes(group, by_source),
          using = for({_key, class} = one <- classes, any?(class, uses?), do: one),
          using != [] do
        %{
          artifact: artifact,
          group: group,
          elements: Enum.flat_map(group, &by_source[&1.source]),
          classes: classes,
          using: Enum.sort(using),
          homes: homes[artifact.source]
        }
      end

    bundling =
      found |> Enum.map(& &1.artifact) |> Values.applications(input.elements, input.read)

    for app <- found, do: Map.put(app, :bundling, Map.get(bundling, app.artifact.source, []))
  end

  defp any?(%{class: class, methods: methods}, uses?),
    do: uses?.(class) or Enum.any?(methods, fn {_, method} -> uses?.(method) end)

  # The own classes of the artifacts (not those of their dependencies). Of several with one
  # name the first on the classpath counts.
  defp own_classes(group, by_source) do
    for a <- Enum.reverse(group),
        elements = by_source[a.source],
        methods =
          for(%{type: "function"} = e <- elements, do: e) |> Enum.group_by(& &1.parent),
        %{type: "unit", attributes: attributes} = c <- elements,
        not is_map_key(attributes, "origin"),
        into: %{},
        do: {c.key, %{class: c, methods: Map.new(Map.get(methods, c.id, []), &{&1.key, &1})}}
  end

  @doc "The configuration that an application runs with."
  @spec values(application(), map()) :: {:ok, Values.t()} | {:error, term()}
  def values(app, input) do
    read = &input.read.(&1, "artifact")
    Values.read_artifacts(app.group, read, Zip.default_limits(), app.bundling)
  end

  @doc """
  Where the new `elements` of an application come from, by the `links` to them
  (`SdmapJavaArchive.Applications.origins/4`), and what its artifacts have already.
  """
  @spec origins(map(), application()) ::
          {Applications.origins(), %{String.t() => Element.t()}}
  def origins(result, app) do
    known = Map.new(app.elements, &{&1.id, &1})
    known = Map.merge(known, Applications.known(app.group, app.elements))
    {Applications.origins(result, app.group, known), known}
  end

  @doc "The result of an application with its new elements in the JARs that they come from."
  @spec settled(result, application()) :: result when result: map()
  def settled(result, app) do
    {origins, known} = origins(result, app)
    result |> Map.put(:enrichments, []) |> Applications.settle(origins, known)
  end

  @doc """
  What follows the texts through the methods of an application with the reader `others` of
  all JARs (`SdmapJavaArchive.Others`) and the elements of the map `by_id`. `configured` says
  what the configuration sets (`configured/2`), and `gives` what a call of a library
  gives (`t:SdmapJavaFlow.Texts.gives/0`).
  """
  @spec texts(
          map(),
          %{String.t() => [String.t()]},
          Texts.configured(),
          Texts.gives()
        ) :: Texts.context()
  def texts(app, callers, configured, gives \\ fn _call -> nil end) do
    classes = Map.values(app.classes)
    methods = Enum.flat_map(classes, &Map.values(&1.methods))

    classes
    |> Enum.map(& &1.class)
    |> Classes.index(methods)
    |> Texts.context(app.by_id, callers, app.others, configured, %{}, gives)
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

  ## Uses of paths

  # Every use of a path in the artifact's methods: the method, the line,
  # how it is used, and its paths (or :unresolved).
  defp uses(app) do
    calls =
      for {key, %{class: class, methods: methods}} <- app.using,
          {:ok, bytes} <- [app.others.(class)],
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: Apis.targets())],
          m <- parsed.methods,
          method = methods["#{key}##{m.name}#{m.descriptor}"],
          method != nil,
          fields = call_fields(m),
          site <- Texts.sites(app.texts, method, m),
          use <- site_uses(site, fields),
          value = value_of(site, use.where),
          value != nil,
          at = method |> CallPlaces.read() |> CallPlaces.place(site),
          do: {{use.access, base(use.form, key), contract(use.form, site)}, {method, at, value}}

    read = &paths(app, &1, &2)

    for {{_access, _base, contract}, place, at, {access, path}} <-
          Texts.placed(app.texts, calls, read),
        access <- accesses(app, place, access, contract),
        do: %{method: place, at: at, access: access, paths: [path]}
  end

  # A folder that a scheduled method lists is also where files arrive that
  # start it.
  defp accesses(app, method, :read, {:folder, _patterns}) do
    if MapSet.member?(app.scheduled, method.id), do: [:read, :trigger], else: [:read]
  end

  defp accesses(_app, _method, access, _contract), do: [access]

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
  defp paths(app, {access, base, contract}, value) do
    for {resolved, sources} <- resolve(app.values, text(app, value)) do
      case SdmapFiles.location(resolved, base) do
        {:file, path} -> {access, file(path, contract, sources)}
        {:classpath, name, package} -> {access, resources(app, name, package)}
        :other -> {access, :skip}
      end
    end
  end

  @doc """
  A traced value as text, with `{}` for what the code computes and the `${…}`
  of settings as written; `app` has the `classes` and `texts`.
  """
  @spec text(map(), [Addresses.part()]) :: String.t()
  def text(app, value) do
    known = &Texts.once(app.texts, {:field_text, &1}, fn -> field_text(app, &1) end)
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

  defp resources(app, name, package) do
    case SdmapFiles.resources(app.resources, name, package) do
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

  @doc "What the configuration sets, see `t:SdmapJavaFlow.Texts.configured/0`."
  @spec configured(map(), term()) :: String.t() | nil
  def configured(_app, {:asked, call, texts}), do: SdmapSpringConfig.asked(call, texts)

  def configured(_app, {method, index}) do
    annotations = Enum.at(method.attributes["parameter_annotations"] || [], index) || []

    value_of_annotations(annotations) ||
      value_of_annotations(method.attributes["annotations"] || [])
  end

  def configured(app, member), do: field_text(app, member)

  @doc """
  A field or property as text: the `@Value` expression on it, or on the
  constructor parameter that is stored in it, or its key in a
  `@ConfigurationProperties` class; nil if none.
  """
  @spec field_text(map(), Addresses.member()) :: String.t() | nil
  def field_text(app, {owner, name, _descriptor}) do
    with %{class: class, methods: methods} <- app.classes[owner] do
      field_value(class, name) || parameter_value(app, class, methods, name) ||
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

  # Only such a constructor is a reason to read the class file.
  defp parameter_value(app, class, methods, name) do
    with true <- Enum.any?(methods, &sets_parameter?/1),
         {:ok, bytes} <- app.others.(class),
         {:ok, parsed} <- ClassFile.parse(bytes, copies: true) do
      Enum.find_value(parsed.methods, &constructor_value(class, methods, &1, name))
    else
      _ -> nil
    end
  end

  defp sets_parameter?({key, %{attributes: %{"parameter_annotations" => parameters}}}),
    do: key =~ "#<init>(" and Enum.any?(parameters, &value_of_annotations(&1 || []))

  defp sets_parameter?(_method), do: false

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
      %{"type" => @value, "values" => %{"value" => v}} when is_binary(v) ->
        SdmapSpringConfig.expression(v)

      _ ->
        nil
    end)
  end

  ## The contribution

  defp contribution(uses, app, loc) do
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
      |> Enum.map(fn {address, group} -> trigger(app.artifact, address, group) end)

    handles =
      for {element, group} <- triggers,
          method_id <- group |> Enum.map(& &1.method.id) |> Enum.uniq() |> Enum.sort(),
          do: Link.new("handles", method_id, element.id, %{"heuristic" => true})

    datasets =
      resolved
      |> Enum.group_by(& &1.address)
      |> Enum.sort()
      |> Enum.map(fn {address, group} -> dataset(app.artifact, address, group) end)

    links =
      for {element, group} <- datasets,
          {{method_id, access}, rs} <-
            group |> Enum.group_by(&{&1.method.id, &1.access}) |> Enum.sort(),
          do: Link.new(link_type(access), method_id, element.id, link_attributes(rs))

    %{
      elements: for({e, _} <- datasets ++ triggers, not is_map_key(app.by_id, e.id), do: e),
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
