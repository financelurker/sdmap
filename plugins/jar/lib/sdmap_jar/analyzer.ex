# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Analyzer do
  @moduledoc """
  Analyzer `jar`: turns the JARs of `jar` sources into the Java structure of
  the map.

  For each source it reads the item `artifact` and finds:

    * the `artifact` itself, with its layout (`spring-boot`, `war`, `ear`
      or `plain`) and, if the JAR names them, its Maven coordinates (from
      `META-INF/maven/…/pom.properties`, or else from Spring Boot's
      `META-INF/build-info.properties` below the classpath root), main
      and start class, and the Spring Boot version that packaged it
    * a `library` for each JAR bundled in `BOOT-INF/lib/` or `WEB-INF/lib/`,
      and in an EAR for each module (a `.war`, `.jar` or `.rar` at its top
      level) and each JAR in `lib/`, with name and version from its
      `pom.properties`; libraries are not analyzed further (their code is
      described by their own maps, see the `sdmap` plugin)
    * a `package`, `class` and `method` for the artifact's own classes, with
      access flags, annotations, fields and, from generic signatures, the
      generic super class and interfaces, the generic types of fields
      (`generic_type`) and of method parameters and results
      (`generic_parameters`, `generic_returns`), each only where it says
      more than the erased type; and the `parameter_names` of a method,
      where its class file has them for every parameter (compiled with
      `-parameters`, or with debug information)
    * `calls` links between the artifact's own methods, including calls into
      lambda bodies, with the attribute `order`: the rank of the call among
      the caller's calls, by first occurrence in its bytecode, and
      `dispatch: true` where the call may reach an overriding method;
      `implements` links from each method to the nearest methods without
      code it implements (abstract methods, interface methods without a
      default) and `overrides` links to the nearest methods with code it
      overrides, each with `via` where a class implements an interface
      method with a method it inherits (see
      `SdmapJavaArchive.Hierarchy.overrides/1`); `references` links
      between its own classes; and `copies` links from an own class to
      another one that code copies its field values into (see
      `SdmapJavaArchive.Copies`), with the pairs of fields (`fields`: `from`,
      `to` and the converting method `via`, if any) and the methods that
      copy them (`methods`); getters and setters count where they are plain
      accessors (`property`), constructors where they store the parameter
      in a field
    * `intercepts` links from the advice that the compiler of AspectJ wove
      into the classes, which are read as they were before (see
      `SdmapJar.Woven`)
    * a `resource_file` for each file it ships besides its classes, such
      as a configuration file, a template or a page (`SdmapJar.Files`),
      which other analyzers read through the source
      (`SdmapJar.Connector.file_reader/1`)
    * its public API, as the technology `java` of the specification defines
      it: an `operation` for each `public` or `protected` method and
      constructor of a public class, with an `exposes` link from the
      method. The attribute `java` says whether it is `protected`,
      `static`, `deprecated` and, if the artifact has a module descriptor,
      `exported`. Every artifact gets its API, also an application; which
      contracts a map exposes, queries and outputs decide (see
      `SdmapSpec.Contract.exposed/2`)

  A call names a class, but the method may be declared in a super class or,
  as a default method, in a super interface: it is resolved as the JVM
  resolves it (see `SdmapJavaArchive.Hierarchy`), among the artifact's own
  classes. A virtual call of a method that an own class inherits from a
  library or the JDK (see `SdmapJavaArchive.Hierarchy.resolve/2`) leads to a
  `method` of that class with the attribute `inherited`, the types it may
  come from, and without access flags or code; the own methods that
  override or implement it link to it. A call is `dispatch: true` if the
  bytecode invokes it virtually (`invokevirtual`, `invokeinterface`, or a
  method reference of that kind) and the method it resolves to can be
  overridden (see
  `SdmapJavaArchive.Hierarchy.overridable?/2`). A call that resolves to
  several equally specific default methods, which javac never produces, is
  reported as a warning and gets no link. In the control flow, each call
  of a method, a method reference included, is `dispatch: true` where the
  `calls` link to that method is, and then names its `receiver`, the class
  the bytecode names, where that is not the method's class.

  A virtual call that names a type of a bundled library, which own classes
  extend or implement directly, leads to an inherited `method` of that
  type: the type is a `class` with only its `kind`, a child of its
  `library`, so that the own methods that implement the call link to it.
  If another `jar` source of the map holds the type as an own class with
  every such method, the links lead there and the type is left out.

  An application and the JARs that only it bundles (`SdmapJavaArchive.Applications`)
  are analyzed as one, unless two of them have a class of the same name; each class
  stays in the source of its JAR. The `jar` sources of one map are joined after that: calls
  that name a class of another source, methods inherited from one and
  methods that override or implement one of its methods are resolved over
  the classes of all sources (see `SdmapJar.Across`).

  Nested classes are named after their outer class's part of the name;
  the class body of an enum constant (`Op$1`) after the constant (`ADD`),
  as the enum's static initializer creates them. A class whose name ends
  with `$`, such as the object that Scala allows next to a class of the same
  name, is not nested in that class.

  An EAR is an archive with `META-INF/application.xml` or with a `.war`
  at its top level and no classes of its own at `BOOT-INF/classes/` or
  `WEB-INF/classes/`. Its classes, if any, are not read: an EAR holds its
  code in its modules.

  Nested classes are children of their outer class. Problems with single
  entries, such as a malformed class file, are reported as warnings and the
  entry is skipped.

  ## Options

  `max_entries`, `max_entry_size`, `max_total_size` and `max_ratio` override
  the limits of `SdmapJavaArchive.Zip`.

  `control_flow` (boolean, default `true`): whether each method with code
  gets the attribute `control_flow`, its control flow as a graph (see
  `SdmapJavaArchive.ControlFlow`). It makes the map larger; `false` leaves
  it out.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJar.{Across, Answers, Files, Handed, Injected, Kept, Keyed, Lambdas}
  alias SdmapJar.{LibraryTypes, LoadTime, Woven}

  alias SdmapJavaArchive.{
    Applications,
    Chains,
    ClassFile,
    Concurrent,
    Constants,
    Creation,
    Descriptor
  }

  alias SdmapJavaArchive.{Endings, Exceptions, Fields, Hierarchy, Implied, Objects, Outside}

  alias SdmapJavaArchive.{
    Passed,
    Properties,
    Quiet,
    Reflection,
    Switches,
    Transactions,
    Unreadable
  }

  alias SdmapJavaArchive.{Weaving, Zip}
  alias SdmapJavaFlow.EnumConstants
  alias SdmapSdk.{Analyzer.Contribution, ClassName, Diagnostic, Element, Link, Options, Parallel}
  alias SdmapSpec.Contract

  @limit_keys ~w(max_entries max_entry_size max_total_size max_ratio)

  @impl true
  def type, do: "jar"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: []

  @impl true
  def provides,
    do: [
      "artifact",
      "calls",
      "unit",
      "copies",
      "exposes:java",
      "implements",
      "intercepts",
      "library",
      "function",
      "operation:java",
      "overrides",
      "namespace",
      "references",
      "resource_file"
    ]

  @impl true
  def reads, do: []

  @doc "Applies if the snapshot has a source of type `jar`."
  @impl true
  def applies?(input), do: Enum.any?(input.sources, &(&1.type == "jar"))

  @impl true
  def validate_options(options), do: Options.check(options, &option_error/2)

  defp option_error(key, value) when key in @limit_keys do
    if is_integer(value) and value > 0, do: [], else: [{"/" <> key, "must be a positive integer"}]
  end

  defp option_error("control_flow", value) do
    if is_boolean(value), do: [], else: [{"/control_flow", "must be true or false"}]
  end

  defp option_error(key, _value), do: [{"/" <> key, "is not an option of the jar analyzer"}]

  # The words of the heap that parses a class.
  @class_words 400_000

  @impl true
  def analyze(input), do: analyze(input, max_concurrency: System.schedulers_online())

  @doc """
  Like `c:SdmapSdk.Analyzer.analyze/1`, with the number of class files parsed
  at the same time. The result does not depend on it.
  """
  @spec analyze(SdmapSdk.Analyzer.Input.t(), keyword()) :: {:ok, Contribution.t()}
  def analyze(input, opts) do
    limits = Zip.limits(input.options)

    sources = Enum.filter(input.sources, &(&1.type == "jar"))

    opts = Keyword.put(opts, :control_flow, Map.get(input.options, "control_flow", true))

    {{elements, functions, links, diagnostics}, _forget} =
      input.apart.(fn -> input |> analyze_sources(sources, limits, opts) |> joined() end)

    {elements, failed} =
      0..(tuple_size(elements) - 1)//1
      |> Enum.to_list()
      |> Parallel.map({elements, functions}, &with_steps_or_cut/2,
        workers: opts[:max_concurrency]
      )
      |> Enum.unzip()

    elements = with_containers(elements)
    diagnostics = Enum.concat(failed) ++ diagnostics

    {:ok, %Contribution{elements: elements, links: links, diagnostics: diagnostics}}
  end

  # What each group of sources gives, and each source that cannot be read: an application
  # and the JARs that only it bundles are analyzed as one.
  defp analyze_sources(input, [source], limits, opts) do
    SdmapSdk.Analyzer.map_nested(input, [source], "sources", & &1.id, fn source, input ->
      opts = with_input(opts, input)

      with %{artifact: _} = jar <- open(source, input.read, limits, opts),
           do: kept([jar], input, opts)
    end)
  end

  defp analyze_sources(input, sources, limits, opts) do
    {jars, failed} =
      input
      |> SdmapSdk.Analyzer.map_nested(sources, "sources", & &1.id, fn source, input ->
        open(source, input.read, limits, with_input(opts, input))
      end)
      |> Enum.split_with(&is_map_key(&1, :artifact))

    groups = groups(jars)
    opts = Keyword.put(opts, :across, match?([_, _ | _], groups))
    build = fn jars, input -> kept(jars, input, with_input(opts, input)) end

    failed ++
      SdmapSdk.Analyzer.map_nested(input, groups, "applications", &hd(&1).source.id, build)
  end

  defp with_input(opts, input),
    do: Keyword.merge(opts, progress: input.progress, apart: input.apart)

  # The JARs in groups, the application first. One with a class that another of its
  # group has too stays alone: which of the two runs depends on the classpath.
  defp groups(jars) do
    by_source = Map.new(jars, &{&1.source.id, &1})
    artifacts = Enum.map(jars, & &1.artifact)

    applications =
      for {source, homes} <-
            SdmapSql.homes_by_source(
              artifacts,
              Enum.flat_map(jars, &[&1.artifact | &1.libraries])
            ),
          bundling =
            for({home, _namespace} <- homes, home.source != source, do: {home.source, []}),
          bundling != [],
          into: %{},
          do: {source, bundling}

    artifacts
    |> Applications.groups(applications)
    |> Enum.flat_map(fn group ->
      group |> Enum.map(&by_source[&1.source]) |> with_own_classes()
    end)
  end

  defp with_own_classes([_alone] = group), do: [group]

  defp with_own_classes([application | jars]) do
    {apart, {group, _seen}} =
      Enum.flat_map_reduce(jars, {[application], class_paths(application)}, fn jar,
                                                                               {group, seen} ->
        own = class_paths(jar)

        if MapSet.disjoint?(own, seen),
          do: {[], {[jar | group], MapSet.union(seen, own)}},
          else: {[[jar]], {group, seen}}
      end)

    [Enum.reverse(group) | apart]
  end

  defp class_paths(jar) do
    for {_entry, path} <- jar.classes,
        Path.basename(path) != "package-info.class",
        into: MapSet.new(),
        do: path
  end

  # The elements of all sources, where the function with a key is among them, the
  # links and the diagnostics.
  defp joined(results) do
    {elements, links} =
      external_in_sources(
        Enum.flat_map(results, & &1.elements),
        Enum.flat_map(results, & &1.links)
      )

    {elements, links} =
      case for(%{across: %{} = across} <- results, do: across) do
        [_, _ | _] = across -> Across.join(elements, links, across)
        _ -> {elements, links}
      end

    {elements, failures} =
      Unreadable.run(elements, &(&1 |> Constants.only_final() |> EnumConstants.with_held()))

    functions =
      for {%Element{type: "function"} = e, i} <- Enum.with_index(elements),
          into: %{},
          do: {e.key, i}

    sources = if failures != [], do: Map.new(elements, &{&1.key, &1.source})
    failed = for f <- failures, do: Unreadable.error(f, %{"source" => sources[f.code]})

    {List.to_tuple(elements), functions, links,
     failed ++ Enum.flat_map(results, & &1.diagnostics)}
  end

  defp with_steps_or_cut(i, {elements, _functions} = all) do
    case Unreadable.attempt(i, &with_steps(&1, all)) do
      {:ok, element} ->
        {element, []}

      {:failed, error, trace} ->
        element = elem(elements, i)
        failure = %{code: element.key, place: Unreadable.place(error, trace)}
        [cut] = Unreadable.without([element], [failure])
        {cut, [Unreadable.error(failure, %{"source" => element.source})]}
    end
  end

  # Adds to `steps` the chains and where a method creates an object, which
  # takes the methods of every source: a setter may be a class's of
  # another one.
  defp with_steps(i, {elements, functions}) do
    lookup = &with at when at != nil <- functions[&1], do: elem(elements, at).attributes
    element = elem(elements, i)

    with %Element{type: "function", attributes: %{"control_flow" => flow} = attributes} <- element,
         steps = Map.get(attributes, "steps", []),
         chains = Chains.of(flow, steps, "java", SdmapJar.Streams, lookup),
         [_ | _] = found <-
           chains ++ Creation.of(flow, steps, "java", &Creation.Roles.role(&1, lookup)) do
      {steps, _none} = SdmapSdk.Steps.join(steps, found)
      %{element | attributes: Map.put(attributes, "steps", steps)}
    else
      _ -> element
    end
  end

  defp with_containers(elements) do
    found = SdmapJavaArchive.Containers.by_artifact(elements, SdmapJar.Containers.table())

    for e <- elements do
      case found[e.id] do
        nil -> e
        containers -> %{e | attributes: Map.put(e.attributes, "containers", containers)}
      end
    end
  end

  # An external type of one source (a class in a library, see
  # external_element/4) that another source of the map holds as a class of
  # its own, with every method that calls name: the links lead to those
  # methods instead, and the external type is left out.
  defp external_in_sources(elements, links) do
    libraries = for %Element{type: "library", id: id} <- elements, into: MapSet.new(), do: id

    {external, own} =
      elements
      |> Enum.filter(&(&1.type == "unit"))
      |> Enum.split_with(&MapSet.member?(libraries, &1.parent))

    own =
      own
      |> Enum.sort_by(&{&1.key, &1.source})
      |> Enum.uniq_by(& &1.key)
      |> Map.new(&{&1.key, &1})

    methods = for %Element{type: "function"} = e <- elements, do: e
    by_id = Map.new(methods, &{&1.id, &1})
    by_class = Enum.group_by(methods, & &1.parent)

    moved =
      for class <- external,
          target = own[class.key],
          target != nil,
          stubs = Map.get(by_class, class.id, []),
          targets =
            Enum.map(stubs, fn m ->
              SdmapSpec.Id.element_id("function", target.source, m.key)
            end),
          Enum.all?(targets, &Map.has_key?(by_id, &1)),
          {from, to} <- [{class.id, target.id} | Enum.zip(Enum.map(stubs, & &1.id), targets)],
          into: %{},
          do: {from, to}

    if moved == %{}, do: {elements, links}, else: moved(elements, links, moved)
  end

  defp moved(elements, links, moved) do
    move = &Map.get(moved, &1, &1)

    {Enum.reject(elements, &Map.has_key?(moved, &1.id)),
     links
     |> Enum.map(&%{&1 | from: move.(&1.from), to: move.(&1.to)})
     |> Enum.uniq()}
  end

  # A source with its artifact and its libraries, or what is wrong with it.
  defp open(source, read, limits, opts) do
    loc = %{"source" => source.id, "item" => "artifact"}

    with {:ok, item} <- fetch_item(source),
         {:ok, bytes} <- read.(source.id, "artifact"),
         {:ok, entries, problems} <- entries(bytes, limits, loc, item) do
      jar = %{
        source: source,
        item: item,
        bytes: bytes,
        entries: entries,
        loc: loc,
        limits: limits
      }

      with_libraries(jar, Enum.map(problems, &entry_problem(&1, loc)), opts)
    else
      {:error, %Diagnostic{} = d} ->
        %{elements: [], links: [], diagnostics: [d]}

      {:unread, %Diagnostic{} = d, item} ->
        attributes = %{
          "sha256" => item.sha256,
          "size" => item.size,
          "unread" => to_string(d.code)
        }

        opts = [name: artifact_name(item, %{}), attributes: compact(attributes)]
        artifact = Element.new("artifact", source.id, "artifact", opts)
        %{elements: [artifact], links: [], diagnostics: [d]}
    end
  end

  defp entries(bytes, limits, loc, item) do
    with {:error, diagnostic} <- Zip.open(bytes, limits, loc), do: {:unread, diagnostic, item}
  end

  defp fetch_item(source) do
    case Enum.find(source.items, &(&1.key == "artifact")) do
      nil ->
        {:error,
         Diagnostic.error(:missing_artifact, "the source has no item \"artifact\"", %{
           "source" => source.id
         })}

      item ->
        {:ok, item}
    end
  end

  defp entry_problem({entry, reason}, loc),
    do:
      Diagnostic.warning(
        :skipped_entry,
        "skipped an entry: #{reason}",
        Map.put(loc, "entry", to_string(entry))
      )

  ## Building elements

  defp with_libraries(jar, problems, opts) do
    layout = layout(jar.entries)
    {classes_prefix, lib_prefixes} = prefixes(layout)
    {coordinates, coord_warnings} = own_coordinates(jar, classes_prefix)
    {module, module_warnings} = module_info(jar, classes_prefix)
    manifest = manifest(jar)

    artifact =
      Element.new("artifact", jar.source.id, "artifact",
        name: artifact_name(jar.item, coordinates),
        attributes:
          compact(%{
            "sha256" => jar.item.sha256,
            "size" => jar.item.size,
            "layout" => layout,
            "purl" => coordinates[:purl],
            "group" => coordinates[:group],
            "artifact" => coordinates[:artifact],
            "version" => coordinates[:version],
            "main_class" => manifest["Main-Class"],
            "start_class" => manifest["Start-Class"],
            "spring_boot_version" => manifest["Spring-Boot-Version"],
            "module" => module && module.name
          })
      )

    lib_entries = library_entries(jar, lib_prefixes)
    class_entries = class_entries(jar, classes_prefix)
    report = progress(opts[:progress], length(lib_entries) + length(class_entries))
    {libraries, lib_warnings, bundled} = libraries(jar, lib_entries, artifact, report, opts)

    Map.merge(jar, %{
      artifact: artifact,
      libraries: libraries,
      bundled: bundled,
      prefix: classes_prefix,
      classes: class_entries,
      module: module,
      namespace: api_namespace(coordinates),
      diagnostics: problems ++ coord_warnings ++ module_warnings ++ lib_warnings
    })
  end

  # What `build/2` gives, from an earlier build if nothing it depends on has changed.
  defp kept([%{limits: limits} | _] = jars, input, opts) do
    sources = for jar <- jars, do: {jar.source.id, jar.item}
    key = {sources, limits, opts[:control_flow], opts[:across] == true}
    input.keep.(key, fn -> build(jars, opts) end)
  end

  # The elements and links of the `jars`, an application and those that it bundles.
  defp build([application | _] = jars, opts) do
    libraries = jars |> Enum.map(&length(&1.libraries)) |> Enum.sum()
    total = jars |> Enum.map(&length(&1.classes)) |> Enum.sum()
    report = progress(opts[:progress], libraries + total)

    # They take the time of a step over all classes.
    resources =
      for %{bytes: bytes, entries: entries, prefix: prefix, artifact: artifact, loc: loc} <- jars,
          do: Parallel.async(fn -> Files.resources(bytes, entries, prefix, artifact, loc) end)

    # The places within methods at which AspectJ may weave while loading.
    aop_files = Enum.flat_map(jars, &aop_files(&1, &1.prefix))
    opts = Keyword.put(opts, :join_points, aop_files != [])

    # A map: what is left of a tuple to take out later keeps the process holding all of it, and
    # so a copy of the classes that are forgotten.
    {%{
       classes: parsed,
       homes: homes,
       unread: unread,
       packages: package_infos,
       warnings: class_warnings,
       advice: advice
     }, forget_parsed} = opts[:apart].(fn -> classes(jars, opts, &report.(libraries + &1)) end)

    # Another source of the map may have more providers.
    services = if opts[:across], do: %{}, else: services(jars, parsed)

    # The library of each class that a library holds; the first by key.
    bundled =
      for jar <- Enum.reverse(jars),
          {library, classes} <- Enum.sort_by(jar.bundled, &elem(&1, 0).key, :desc),
          class <- classes,
          into: %{},
          do: {class, library}

    library_types = LibraryTypes.above(jars, parsed, bundled)

    {java_elements, links, call_warnings, resolved} =
      java(
        {jars, {homes, unread}},
        {{parsed, forget_parsed}, services},
        package_infos,
        {bundled, library_types},
        {opts[:apart], opts[:max_concurrency], opts[:across]}
      )

    {classes, _resolved, _gained, _kept, _concurrent} = resolved

    {java_elements, advice_links} = Woven.links(java_elements, classes, advice)

    {java_elements, load_time_links, load_time_warnings} =
      LoadTime.links(java_elements, aop_files, class_reader(jars), classes, application.loc)

    java_elements =
      if aop_files == [] and advice == %{},
        do: java_elements,
        else: Enum.map(java_elements, &Woven.without_places/1)

    incomplete = MapSet.new(unread, & &1.source)
    own_classes = Enum.group_by(classes, &homes[&1.name])
    own_elements = Enum.group_by(java_elements, & &1.source)

    {elements, api_links, resource_warnings} =
      jars
      |> Enum.zip_with(resources, fn %{source: %{id: id}, artifact: artifact} = jar, found ->
        java = Map.get(own_elements, id, [])

        {api, links} =
          api(artifact, Map.get(own_classes, id, []), java, jar.namespace, jar.module)

        {resources, warnings} = Parallel.await(found)

        {[incomplete(artifact, incomplete) | jar.libraries] ++ java ++ api ++ resources, links,
         warnings}
      end)
      |> unzip3()

    %{
      elements: elements,
      links: links ++ advice_links ++ load_time_links ++ api_links,
      diagnostics:
        Enum.flat_map(jars, & &1.diagnostics) ++
          class_warnings ++ call_warnings ++ load_time_warnings ++ resource_warnings,
      across: if(opts[:across], do: across(jars, resolved, library_types))
    }
  end

  # The artifact, which says that some of its classes could not be read.
  defp incomplete(artifact, incomplete) do
    if artifact.source in incomplete,
      do: %{artifact | attributes: Map.put(artifact.attributes, "unread", "incomplete")},
      else: artifact
  end

  defp unzip3(lists) do
    {as, bs, cs} =
      Enum.reduce(lists, {[], [], []}, fn {a, b, c}, {as, bs, cs} ->
        {[a | as], [b | bs], [c | cs]}
      end)

    {Enum.concat(Enum.reverse(as)), Enum.concat(Enum.reverse(bs)), Enum.concat(Enum.reverse(cs))}
  end

  # The files that name aspects for AspectJ to weave while classes load, in
  # the artifact or below its classpath root.
  defp aop_files(_jar, nil), do: []

  defp aop_files(jar, prefix) do
    for e <- jar.entries,
        SdmapAspectJ.LoadTime.file?(String.replace_prefix(e.name, prefix, "")),
        {:ok, content} <- [Zip.read(jar.bytes, e)],
        do: {e.name, content}
  end

  defp class_reader(jars) do
    entries =
      for jar <- jars, {entry, path} <- jar.classes, into: %{}, do: {path, {jar.bytes, entry}}

    fn class ->
      with {bytes, entry} <- entries[String.replace(class.key, ".", "/") <> ".class"],
           do: Zip.read(bytes, entry)
    end
  end

  # What SdmapJar.Across reads of a group of sources: its classes as the hierarchy
  # needs them, and the calls of each method that it could not resolve.
  defp across(jars, {classes, resolved, gained, kept, concurrent}, libraries) do
    open =
      for class <- classes,
          method <- class.methods,
          own = {class.name, method.name, method.descriptor},
          refs = shifted(open_calls(own, method, resolved), Map.get(gained, own, [])),
          refs != [],
          into: %{},
          do: {method_key(own), refs}

    %{
      id: hd(jars).source.id,
      sources: Enum.map(jars, & &1.source.id),
      classes: Enum.map(classes, &Hierarchy.declared/1),
      libraries: libraries,
      open: open,
      kept: kept,
      concurrent: Concurrent.kept(concurrent),
      uses: Across.uses(classes)
    }
  end

  # The open calls with their places among the calls links of a caller
  # that gains calls (see SdmapJar.Handed), which stand before them.
  defp shifted(open, []), do: open

  defp shifted(open, gained) do
    for {ref, virtual?, before} <- open,
        do: {ref, virtual?, before + Enum.count(gained, fn {_, _, at} -> at <= before end)}
  end

  defp layout(entries) do
    cond do
      Enum.any?(entries, &String.starts_with?(&1.name, "BOOT-INF/classes/")) -> "spring-boot"
      Enum.any?(entries, &String.starts_with?(&1.name, "WEB-INF/classes/")) -> "war"
      Enum.any?(entries, &ear_entry?(&1.name)) -> "ear"
      true -> "plain"
    end
  end

  # Whether the JARs are an application with all that runs with it, and all of it could be read.
  defp complete?([%{artifact: %{attributes: %{"layout" => layout}}} | _], unread),
    do: unread == [] and layout in ~w(spring-boot war ear)

  defp ear_entry?(name),
    do:
      name == "META-INF/application.xml" or
        (String.ends_with?(name, ".war") and not String.contains?(name, "/"))

  # The prefix of the artifact's own classes (nil: none are read) and the
  # folders of bundled archives, each with the extensions that count.
  defp prefixes("spring-boot"), do: {"BOOT-INF/classes/", [{"BOOT-INF/lib/", [".jar"]}]}
  defp prefixes("war"), do: {"WEB-INF/classes/", [{"WEB-INF/lib/", [".jar"]}]}
  defp prefixes("ear"), do: {nil, [{"", [".jar", ".war", ".rar"]}, {"lib/", [".jar"]}]}
  defp prefixes("plain"), do: {"", []}

  defp artifact_name(item, coordinates) do
    cond do
      coordinates[:artifact] -> "#{coordinates[:artifact]} #{coordinates[:version]}"
      Map.get(item, :origin) -> Path.basename(item.origin)
      true -> "artifact"
    end
  end

  defp manifest(jar) do
    case read_entry(jar.bytes, jar.entries, "META-INF/MANIFEST.MF") do
      {:ok, content} -> Properties.parse_manifest(content)
      _ -> %{}
    end
  end

  # The module descriptor of the artifact's own classes: `module-info.class`
  # at the root of its classes, or else, in a multi-release JAR, the one
  # for the highest Java version. A broken one is reported and left out.
  defp module_info(_jar, nil), do: {nil, []}

  defp module_info(jar, prefix) do
    versioned =
      for e <- jar.entries,
          [_, v] <- [Regex.run(~r"\AMETA-INF/versions/([0-9]{1,4})/module-info\.class\z", e.name)],
          do: {String.to_integer(v), e.name}

    candidates =
      [prefix <> "module-info.class" | versioned |> Enum.sort(:desc) |> Enum.map(&elem(&1, 1))]

    case Enum.find(candidates, fn name -> Enum.any?(jar.entries, &(&1.name == name)) end) do
      nil ->
        {nil, []}

      name ->
        with {:ok, bytes} <- read_entry(jar.bytes, jar.entries, name),
             {:ok, %{module: %{} = module}} <- ClassFile.parse(bytes) do
          {module, []}
        else
          {:ok, _class} -> {nil, [entry_problem({name, :not_a_module_descriptor}, jar.loc)]}
          {:error, reason} -> {nil, [entry_problem({name, reason}, jar.loc)]}
        end
    end
  end

  # The artifact's own Maven coordinates, from the pom.properties at the top
  # of the JAR, if there is exactly one, or else from the build information
  # that Spring Boot's Maven and Gradle plugins write (`build.group`,
  # `build.artifact`, `build.version`), which Gradle builds without a
  # pom.properties often have.
  defp own_coordinates(jar, classes_prefix) do
    poms = for e <- jar.entries, pom_properties?(e.name), do: e

    case poms do
      [pom] ->
        case read_entry(jar.bytes, jar.entries, pom.name) do
          {:ok, content} -> {coordinates(Properties.parse_properties(content)), []}
          {:error, reason} -> {%{}, [entry_problem({pom.name, reason}, jar.loc)]}
        end

      _ ->
        build_info(jar, classes_prefix)
    end
  end

  defp build_info(_jar, nil), do: {%{}, []}

  defp build_info(jar, classes_prefix) do
    name = classes_prefix <> "META-INF/build-info.properties"

    case read_entry(jar.bytes, jar.entries, name) do
      {:ok, content} ->
        props = Properties.parse_properties(content)

        {coordinates(%{
           "groupId" => props["build.group"],
           "artifactId" => props["build.artifact"],
           "version" => props["build.version"]
         }), []}

      {:error, :missing} ->
        {%{}, []}

      {:error, reason} ->
        {%{}, [entry_problem({name, reason}, jar.loc)]}
    end
  end

  defp pom_properties?(name),
    do: Regex.match?(~r{\AMETA-INF/maven/[^/]+/[^/]+/pom\.properties\z}, name)

  defp coordinates(%{"groupId" => g, "artifactId" => a, "version" => v})
       when is_binary(g) and is_binary(a) and is_binary(v) and g != "" and a != "" and v != "",
       do: %{group: g, artifact: a, version: v, purl: "pkg:maven/#{g}/#{a}@#{v}"}

  defp coordinates(_props), do: %{}

  defp compact(map), do: map |> Enum.reject(fn {_, v} -> is_nil(v) end) |> Map.new()

  # The providers that `META-INF/services` names for interfaces of the
  # artifact: the lines of a file without their comments.
  defp services(jars, classes) do
    interfaces = for %{name: n, kind: "interface"} <- classes, into: MapSet.new(), do: n

    jars
    |> Enum.map(&services(&1, &1.prefix, interfaces))
    |> Enum.reduce(&Map.merge(&2, &1, fn _interface, a, b -> Enum.uniq(a ++ b) end))
  end

  defp services(jar, prefix, interfaces) do
    # An EAR has no prefix, and no classes either.
    folder = "#{prefix}META-INF/services/"

    # Of entries of the same name the first, as in `read_entry/3`.
    for e <- Enum.reverse(jar.entries),
        String.starts_with?(e.name, folder),
        interface = String.replace_prefix(e.name, folder, ""),
        interface in interfaces,
        {:ok, bytes} <- [Zip.read(jar.bytes, e)],
        String.valid?(bytes),
        into: %{} do
      lines = for line <- String.split(bytes, ["\r", "\n"]), do: line |> String.split("#") |> hd()
      {interface, for(line <- lines, name = String.trim(line), name != "", uniq: true, do: name)}
    end
  end

  defp read_entry(bytes, entries, name) do
    case Enum.find(entries, &(&1.name == name)) do
      nil -> {:error, :missing}
      entry -> Zip.read(bytes, entry)
    end
  end

  ## Libraries

  # Reports `done` of `total` classes and libraries of a source to its
  # progress function, about a hundred times at most.
  defp progress(nil, _total), do: fn _done -> :ok end
  defp progress(_fun, 0), do: fn _done -> :ok end

  defp progress(fun, total) do
    step = max(div(total, 100), 1)

    fn done ->
      if rem(done, step) == 0 or done == total,
        do: fun.(done, total, "classes and libraries"),
        else: :ok
    end
  end

  defp library_entries(jar, prefixes) do
    for e <- jar.entries,
        Enum.any?(prefixes, fn {prefix, extensions} ->
          String.starts_with?(e.name, prefix) and
            not String.contains?(String.replace_prefix(e.name, prefix, ""), "/") and
            String.ends_with?(e.name, extensions)
        end),
        do: e
  end

  defp libraries(jar, jars, artifact, report, opts) do
    # The processes copy what the function holds: not the list of entries.
    outer = %{jar | entries: []}

    {found, warnings} =
      jars
      |> Parallel.stream(&library(outer, &1), Keyword.take(opts, [:max_concurrency]))
      |> Enum.with_index(1)
      |> Enum.map(fn {result, done} ->
        report.(done)
        result
      end)
      |> Enum.unzip()

    # Two bundled JARs with the same coordinates keep their paths as keys.
    dup_purls =
      found
      |> Enum.map(& &1.attrs["purl"])
      |> Enum.reject(&is_nil/1)
      |> Enum.frequencies()
      |> Enum.filter(fn {_, n} -> n > 1 end)
      |> MapSet.new(&elem(&1, 0))

    elements =
      for lib <- found do
        purl = lib.attrs["purl"]
        key = if purl && not MapSet.member?(dup_purls, purl), do: purl, else: "path:" <> lib.path

        {Element.new("library", jar.source.id, key,
           name: lib.name,
           parent: artifact.id,
           layers: ["libraries"],
           attributes: lib.attrs
         ), Map.get(lib, :classes, [])}
      end

    {Enum.map(elements, &elem(&1, 0)), List.flatten(warnings), elements}
  end

  # The names of the classes in a library, without module descriptors and
  # versioned or other entries under META-INF.
  defp library_classes(entries) do
    for %{name: name} <- entries,
        String.ends_with?(name, ".class"),
        not String.starts_with?(name, "META-INF/"),
        Path.basename(name) not in ["module-info.class", "package-info.class"],
        do: name |> String.replace_suffix(".class", "") |> String.replace("/", ".")
  end

  defp library(jar, entry) do
    file = Path.basename(entry.name)
    base = %{path: entry.name, name: file, attrs: %{"path" => entry.name, "size" => entry.size}}

    with {:ok, bytes} <- Zip.read(jar.bytes, entry),
         base = put_in(base.attrs["sha256"], SdmapSpec.Id.digest(bytes)),
         {:ok, entries, _problems} <- Zip.entries(bytes, jar.limits) do
      coords = library_coordinates(bytes, entries, file)

      lib =
        if coords == %{},
          do: base,
          else: %{
            base
            | name: "#{coords.artifact} #{coords.version}",
              attrs:
                Map.merge(base.attrs, %{
                  "purl" => coords.purl,
                  "group" => coords.group,
                  "artifact" => coords.artifact,
                  "version" => coords.version
                })
          }

      {Map.put(lib, :classes, library_classes(entries)), []}
    else
      {:error, reason} ->
        {put_in(base.attrs["unread"], Atom.to_string(reason)),
         [entry_problem({entry.name, reason}, jar.loc)]}
    end
  end

  # A library may contain several pom.properties (for example when it is
  # shaded). Take the only one, or the one matching the file name.
  defp library_coordinates(bytes, entries, file) do
    candidates =
      for e <- entries,
          String.starts_with?(e.name, "META-INF/maven/"),
          String.ends_with?(e.name, "/pom.properties"),
          {:ok, content} <- [Zip.read(bytes, e)],
          coords = coordinates(Properties.parse_properties(content)),
          coords != %{},
          do: coords

    case candidates do
      [one] -> one
      many -> Enum.find(many, %{}, &(file == "#{&1.artifact}-#{&1.version}.jar"))
    end
  end

  ## Classes

  defp class_entries(_jar, nil), do: []

  defp class_entries(jar, prefix) do
    for e <- jar.entries,
        String.starts_with?(e.name, prefix),
        rest = String.replace_prefix(e.name, prefix, ""),
        String.ends_with?(rest, ".class"),
        not String.starts_with?(rest, "META-INF/"),
        prefix != "" or not library_dir?(rest),
        Path.basename(rest) != "module-info.class",
        do: {e, rest}
  end

  # The classes of all `jars`, the source of each by its name, and what else their class
  # files tell.
  defp classes(jars, opts, report) do
    entries = for jar <- jars, {entry, path} <- jar.classes, do: {jar.bytes, entry, path, jar.loc}

    parsed =
      entries
      |> Parallel.stream(
        fn {bytes, entry, _path, _loc} -> parse_class(bytes, entry, opts) end,
        Keyword.take(opts, [:max_concurrency])
      )
      |> Stream.zip(entries)
      |> Enum.with_index(1)
      |> Enum.map(fn {result, done} ->
        report.(done)
        result
      end)

    {ok, warnings} =
      Enum.reduce(parsed, {[], []}, fn
        {{:ok, class}, {_bytes, e, path, loc}}, {ok, warnings} ->
          if class.name == class_name(path),
            do: {[{loc["source"], class} | ok], warnings},
            else: {ok, [entry_problem({e.name, :class_name_does_not_match_path}, loc) | warnings]}

        {{:error, reason}, {_bytes, e, _path, loc}}, {ok, warnings} ->
          d =
            Diagnostic.warning(
              :invalid_class_file,
              "skipped a class file: #{reason}",
              Map.put(loc, "entry", e.name)
            )

          {ok, [d | warnings]}
      end)

    {package_infos, own} =
      Enum.split_with(ok, fn {_source, class} ->
        String.ends_with?(class.name, ".package-info")
      end)

    package_infos =
      Map.new(package_infos, fn {source, info} -> {{source, package_of(info.name)}, info} end)

    homes = Map.new(own, fn {source, class} -> {class.name, source} end)
    classes = own |> Enum.map(&elem(&1, 1)) |> Enum.sort_by(& &1.name)
    {classes, advice} = woven(hd(jars).source.id, classes, entries, opts)

    unread =
      for {{:error, reason}, {bytes, entry, path, loc}} <- parsed,
          Path.basename(path) != "package-info.class",
          do: %{
            source: loc["source"],
            name: class_name(path),
            attributes: Map.put(extended(bytes, entry), "unread", Atom.to_string(reason))
          }

    %{
      classes: classes,
      homes: homes,
      unread: unread,
      packages: package_infos,
      warnings: Enum.reverse(warnings),
      advice: advice
    }
  end

  # What an unread class extends and implements, if its file tells that much.
  defp extended(bytes, entry) do
    with {:ok, content} <- Zip.read(bytes, entry),
         {:ok, %{super: super, interfaces: interfaces}} <- ClassFile.above(content),
         do: compact(%{"super" => super, "interfaces" => interfaces}),
         else: (_ -> %{})
  end

  defp class_name(path),
    do: path |> String.replace_suffix(".class", "") |> String.replace("/", ".")

  # The classes that AspectJ's compiler wove aspects into are read again
  # once the pointcuts are known: they say which advice is for a method and
  # which for a place within it.
  defp woven(source, classes, entries, opts) do
    case for %{woven: %{}} = class <- classes, into: MapSet.new(), do: class.name do
      none when none == %MapSet{} ->
        {classes, %{}}

      woven ->
        advice = Woven.advice(source, classes)
        opts = Keyword.put(opts, :advice, &Woven.decide(advice, &1))

        again =
          for(
            {bytes, entry, path, _loc} <- entries,
            class_name(path) in woven,
            do: {bytes, entry}
          )
          |> Parallel.stream(
            fn {bytes, entry} -> parse_class(bytes, entry, opts) end,
            Keyword.take(opts, [:max_concurrency])
          )
          |> Map.new(fn {:ok, class} -> {class.name, class} end)

        {classes |> Enum.map(&Map.get(again, &1.name, &1)) |> Woven.without_helpers(), advice}
    end
  end

  defp library_dir?(rest), do: String.starts_with?(rest, ["BOOT-INF/", "WEB-INF/"])

  # Each class is parsed in a process of its own, whose heap starts with
  # room for most classes, so that it need not grow step by step.
  defp parse_class(bytes, entry, opts) do
    Process.flag(:min_heap_size, @class_words)

    options =
      [control_flow: opts[:control_flow], copies: true] ++
        Keyword.take(opts, [:advice, :join_points])

    with {:ok, content} <- Zip.read(bytes, entry) do
      case Unreadable.attempt(content, &ClassFile.parse(&1, options)) do
        {:ok, parsed} -> parsed
        {:failed, error, trace} -> without_code(content, options, Unreadable.place(error, trace))
      end
    end
  end

  # A class as it is declared, with the code of its methods not known.
  defp without_code(content, options, place) do
    with {:ok, class} <- ClassFile.parse(content, Keyword.put(options, :control_flow, false)) do
      methods = Enum.map(class.methods, &without_code/1)
      {:ok, class |> Map.put(:unreadable, place) |> Map.put(:methods, methods)}
    end
  end

  defp without_code(%{access: access} = method) do
    if "abstract" in access or "native" in access,
      do: method,
      else: %{method | control_flow: Unreadable.cut()}
  end

  defp package_of(class_name) do
    case String.split(class_name, ".") |> Enum.drop(-1) do
      [] -> ""
      parts -> Enum.join(parts, ".")
    end
  end

  ## Java elements and links

  defp kept_and_concurrent(classes, hierarchy, overriding, injected) do
    passing = Passed.passing(classes)
    concurrent = Parallel.async(fn -> Concurrent.read(classes, hierarchy, passing) end)
    kept = Kept.read(classes, hierarchy, passing, overriding, injected)
    {kept, Parallel.await(concurrent)}
  end

  # What each of `reads` gives for the classes, all at the same time, and the methods whose
  # code one of them could not take.
  defp read_apart(reads, classes, apart) do
    {results, failures} =
      reads
      |> Enum.map(fn read -> fn -> Unreadable.run(classes, read) end end)
      |> Enum.map(fn read -> Parallel.async(fn -> apart.(read) end) end)
      |> Enum.map(&elem(Parallel.await(&1), 0))
      |> Enum.unzip()

    {results, Enum.concat(failures)}
  end

  # The classes that were read again without their code.
  defp parsed_again(classes),
    do: for(%{unreadable: place} = c <- classes, do: %{code: c.name, place: place})

  # What `apart` gives (see `SdmapSdk.Analyzer.Input`) and nothing here forgets is
  # forgotten when the analysis ends: elements still use parts of it.
  defp java(
         {jars, {homes, unread}},
         {{classes, forget}, services},
         package_infos,
         {bundled, libraries},
         {apart, workers, across?}
       ) do
    artifacts = Map.new(jars, &{&1.source.id, &1.artifact})
    locs = Map.new(jars, &{&1.source.id, &1.loc})
    # Not the classes: what keeps them gets a copy of all once they are forgotten.
    by_name = Map.new(classes ++ unread, &{&1.name, Map.take(&1, [:super, :interfaces])})
    above = above_unread(unread, by_name)
    {hierarchy, _} = apart.(fn -> Hierarchy.new(classes, Map.keys(bundled), above, libraries) end)

    homes = Map.merge(homes, Map.new(unread, &{&1.name, &1.source}))
    packages = packages(classes ++ unread, homes, package_infos, artifacts)
    constants = enum_constants(classes)

    {classes, resolved, method_calls, {hierarchy, overriding}, failures} =
      resolve_calls(
        {classes, forget},
        hierarchy,
        services,
        {complete?(jars, unread), across? != true, apart}
      )

    class_elements =
      Map.new(
        classes,
        &{&1.name, class_element(homes[&1.name], &1, by_name, {homes, packages}, constants)}
      )

    class_elements =
      unread
      |> Map.new(&{&1.name, unread_element(&1, by_name, {homes, packages})})
      |> Map.merge(class_elements)
      |> Map.merge(external_elements(resolved, hierarchy, bundled))

    injected = Injected.read(classes, class_elements, &declared_element(&1, &2, class_elements))

    class_elements =
      Map.new(class_elements, fn {name, e} -> {name, Injected.put_fields(e, injected)} end)

    {[method_calls, chains, lambdas, {kept, concurrent}], not_read} =
      [
        method_calls,
        &chains(&1, overriding),
        &Lambdas.read(&1, hierarchy, overriding),
        &kept_and_concurrent(&1, hierarchy, overriding, injected)
      ]
      |> read_apart(classes, apart)

    failures = parsed_again(classes) ++ failures ++ not_read
    classes = Unreadable.without(classes, not_read)
    code = {resolved, method_calls, hierarchy, lambdas}

    {own_methods, gained, lambda_ranks, ranked, in_methods} =
      own_methods(classes, code, {class_elements, kept, concurrent, injected}, chains, workers)

    failures = failures ++ in_methods

    inherited_methods =
      for {_ref, {:ok, {class, name, descriptor} = target}} <- resolved,
          types = Hierarchy.inherited(hierarchy, target),
          types != nil,
          into: %{} do
        method = %{name: name, descriptor: descriptor}
        {target, inherited_element(%{name: class}, method, types, class_elements)}
      end

    method_elements = Map.merge(inherited_methods, own_methods)

    only_kept = Keyed.only_kept(Map.values(own_methods), kept.picks)

    # Ranked by first occurrence in the caller's code: `order` is 0, 1, 2,
    # … over the caller's calls links.
    calls =
      for class <- classes,
          method <- class.methods,
          own = {class.name, method.name, method.descriptor},
          from = method_elements[own],
          {{target, attributes}, rank} <- ranked[own],
          attributes["handed"] != true or {from.key, method_key(target)} not in only_kept,
          to = method_elements[target],
          to != nil,
          do: Link.new("calls", from.id, to.id, Map.put(attributes, "order", rank))

    warnings =
      for {ref, {_, candidates}} <-
            resolved |> Enum.filter(&match?({_, {:ambiguous, _}}, &1)) |> Enum.sort(),
          do: ambiguous_call(ref, candidates, locs[homes[elem(ref, 0)]] || hd(jars).loc)

    overrides =
      for {from, to, via, kind} <- overriding,
          from_element = method_elements[from],
          to_element = method_elements[to],
          from_element != nil and to_element != nil,
          do: Link.new(Atom.to_string(kind), from_element.id, to_element.id, via_attributes(via))

    lambdas = lambda_links(classes, hierarchy, method_elements, overrides, lambda_ranks)

    references =
      for class <- classes,
          ref <- class.references,
          target = class_elements[ref],
          target != nil,
          do: Link.new("references", class_elements[class.name].id, target.id)

    copies = copies_links(classes, hierarchy, class_elements)

    elements = Map.values(packages) ++ Map.values(class_elements) ++ Map.values(method_elements)

    {elements, calls ++ Enum.uniq(overrides ++ lambdas ++ references ++ copies),
     warnings ++ not_known(classes, failures, &locs[homes[&1]]),
     {classes, resolved, gained, kept, concurrent}}
  end

  # The packages of the classes, one for each JAR with classes of it, by source and name.
  defp packages(classes, homes, package_infos, artifacts) do
    classes
    |> Enum.map(&{homes[&1.name], package_of(&1.name)})
    |> Enum.uniq()
    |> Map.new(fn {source, pkg} = key ->
      info = package_infos[key]

      {key,
       Element.new("namespace", source, package_key(pkg),
         parent: artifacts[source].id,
         layers: ["java"],
         attributes: if(info, do: %{"annotations" => info.annotations}, else: %{})
       )}
    end)
  end

  # The elements of the methods with code, their control flows resolved,
  # the calls that methods gain (see SdmapJar.Handed) beyond their own, the
  # lambdas that never run, that they only keep, and that may not run
  # (see SdmapJar.Lambdas), and all calls of each method in their order.
  defp own_methods(classes, code, context, chains, workers) do
    known = {code, context, chains, undoing(classes, code)}

    own = fn class, known -> for m <- class.methods, do: own_or_cut(class, m, known) end

    classes
    |> SdmapSdk.Parallel.map(known, own, workers: workers)
    |> Enum.concat()
    |> then(fn methods ->
      {Map.new(methods, &{&1.own, &1.element}),
       for(%{own: own, new: [_ | _] = new} <- methods, into: %{}, do: {own, new}),
       Map.new(methods, &{&1.own, &1.lambdas}), Map.new(methods, &{&1.own, &1.calls}),
       for(%{failure: failure} <- methods, do: failure)}
    end)
  end

  defp own_or_cut(class, method, known) do
    case Unreadable.attempt(method, &own_method(class, &1, known)) do
      {:ok, own} ->
        own

      {:failed, error, trace} ->
        key = method_key({class.name, method.name, method.descriptor})
        failure = %{code: key, place: Unreadable.place(error, trace)}

        class
        |> own_method(%{method | control_flow: Unreadable.cut()}, known)
        |> Map.put(:failure, failure)
    end
  end

  defp own_method(class, method, {code, context, chains, undoing}) do
    {class_elements, kept, concurrent, injected} = context
    {resolved, method_calls, hierarchy, lambdas} = code
    own = {class.name, method.name, method.descriptor}
    calls = for {{target, _dispatch?}, _rank} <- method_calls[own], do: target

    {flow, ranks} =
      method.control_flow
      |> resolve_flow(resolved, method_calls[own])
      |> Lambdas.flow(method.lambdas, lambdas)

    {flow, new} =
      flow
      |> without_helpers()
      |> Handed.flow(own, Enum.map(calls, &method_key/1), hierarchy, kept)

    flow = flow |> Concurrent.mark(concurrent) |> marked(undoing)
    method = %{method | control_flow: flow}
    element = method_element(class, method, {class_elements, injected}, chains)
    new = Enum.reject(new, &(elem(&1, 0) in calls))

    %{
      own: own,
      element: element,
      new: new,
      lambdas: ranks,
      calls: ranked(method_calls[own], new, ranks)
    }
  end

  # The methods whose calls may undo what the code wrote before, each asked once. Of those
  # of the map, only the ones that a class inherits from a library can.
  defp undoing(classes, {_resolved, method_calls, hierarchy, _lambdas}) do
    called =
      for {_from, calls} <- method_calls, {{target, _dispatch?}, _rank} <- calls, do: target

    own = Map.new(Map.keys(method_calls) ++ called, &{method_key(&1), &1})

    inherited =
      for {key, {_, name, descriptor} = target} <- own,
          types = Hierarchy.inherited(hierarchy, target),
          Enum.any?(types, &undoes?(method_key({&1, name, descriptor}))),
          into: MapSet.new(),
          do: key

    named =
      for %{methods: methods} <- classes,
          %{control_flow: %{"nodes" => nodes}} <- methods,
          %{"kind" => "call", "method" => key} <- nodes,
          not is_map_key(own, key),
          uniq: true,
          do: key

    for key <- named, undoes?(key), into: inherited, do: key
  end

  defp undoes?(key),
    do: Transactions.step(%{"method" => key}) in [:undoes, :marks] or Outside.unknown?(key)

  defp marked(%{"nodes" => nodes} = flow, undoing) do
    nodes =
      for node <- nodes do
        if node["kind"] == "call" and node["lambda"] != true and node["method"] in undoing,
          do: Map.put(node, "undoes", "possible"),
          else: node
      end

    %{flow | "nodes" => nodes}
  end

  defp marked(flow, _undoing), do: flow

  # The calls of a method with those it gains (see SdmapJar.Handed), each
  # before the call of its own that follows it in the code, with the
  # attributes of its link, without the lambdas that never run.
  defp ranked(calls, gained, lambdas) do
    own =
      for {{target, dispatch?}, rank} <- calls, method_key(target) not in lambdas.never do
        runs =
          cond do
            method_key(target) in lambdas.kept -> %{"handed" => true}
            method_key(target) in lambdas.possible -> %{"runs" => "possible"}
            true -> %{}
          end

        {{rank, 1}, {target, Map.merge(runs, dispatch(dispatch?))}}
      end

    new =
      for {target, how, before} <- gained do
        handed = if how in [:called, :virtual], do: %{}, else: %{"handed" => true}
        {{before, 0}, {target, Map.merge(handed, dispatch(how in [:virtual, :dispatched]))}}
      end

    (new ++ own) |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1)) |> Enum.with_index()
  end

  defp dispatch(true), do: %{"dispatch" => true}
  defp dispatch(false), do: %{}

  # A `copies` link from each own class to each other own class that code
  # copies field values into (see `SdmapJavaArchive.Copies`), with the pairs
  # of fields and the methods that copy them. A getter or setter counts
  # only if it is a plain accessor (`property`), a constructor argument only
  # if the constructor stores the parameter in a field as it is.
  defp copies_links(classes, hierarchy, class_elements) do
    by_name = Map.new(classes, &{&1.name, &1})

    methods =
      for class <- classes, method <- class.methods, into: %{} do
        {{class.name, method.name, method.descriptor}, method}
      end

    known = %{hierarchy: hierarchy, by_name: by_name, methods: methods}

    for class <- classes,
        method <- class.methods,
        copy <- method.copies,
        {:ok, {from_class, from_field}} <- [copy_end(copy.from, :read, known)],
        {:ok, {to_class, to_field}} <- [copy_end(copy.to, :write, known)],
        from_class != to_class,
        from = class_elements[from_class],
        to = class_elements[to_class],
        from != nil and to != nil do
      {{from.id, to.id}, field_pair(from_field, to_field, copy.via),
       method_key({class.name, method.name, method.descriptor})}
    end
    |> Enum.group_by(&elem(&1, 0), &Tuple.delete_at(&1, 0))
    |> Enum.sort()
    |> Enum.map(fn {{from, to}, entries} ->
      fields = entries |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort_by(&pair_key/1)
      methods = entries |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort()
      Link.new("copies", from, to, %{"fields" => fields, "methods" => methods})
    end)
  end

  # The class and field at one end of a copy.
  defp copy_end({:call, ref}, access, known) do
    with {:ok, {class, _, _} = target} <- Hierarchy.resolve(known.hierarchy, ref),
         %{property: {^access, field}} <- known.methods[target],
         do: {:ok, {class, field}},
         else: (_ -> :error)
  end

  defp copy_end({:field, {class, name, _descriptor}}, _access, known),
    do: field_owner(known.by_name, class, name, 0)

  defp copy_end({:argument, constructor, index}, :write, known) do
    with {class, _, _} <- constructor,
         %{parameter_fields: fields} <- known.methods[constructor],
         {^index, field} <- List.keyfind(fields, index, 0),
         do: {:ok, {class, field}},
         else: (_ -> :error)
  end

  # The own class that declares a field, from the class the bytecode names
  # up through its super classes.
  defp field_owner(_by_name, _class, _name, depth) when depth > 64, do: :error

  defp field_owner(by_name, class, name, depth) do
    case by_name[class] do
      nil ->
        :error

      c ->
        if Enum.any?(c.fields, &(&1.name == name and "static" not in &1.access)),
          do: {:ok, {class, name}},
          else: field_owner(by_name, c.super, name, depth + 1)
    end
  end

  @boxes ~w(Boolean Byte Character Short Integer Long Float Double)
         |> Enum.map(&("java.lang." <> &1))

  defp field_pair(from, to, via) do
    pair = %{"from" => from, "to" => to}

    case via do
      nil ->
        pair

      {class, name, _} = call ->
        if boxing?(class, name), do: pair, else: Map.put(pair, "via", method_key(call))
    end
  end

  # Boxing and unboxing, which javac adds where a primitive meets its box.
  defp boxing?(class, name),
    do: class in @boxes and (name == "valueOf" or String.ends_with?(name, "Value"))

  defp pair_key(pair), do: {pair["from"], pair["to"], pair["via"] || ""}

  # An `implements` link with `lambda: true` from the method that each
  # lambda or method reference calls to the interface method it
  # implements, where both are in the map (the interface method also as an
  # inherited one) and no overriding link joins them already.
  defp lambda_links(classes, hierarchy, method_elements, overrides, ranks) do
    linked = MapSet.new(overrides, &{&1.from, &1.to})

    for class <- classes,
        method <- class.methods,
        {target, interface_method} <- method.lambdas,
        {:ok, from} <- [Hierarchy.resolve(hierarchy, target)],
        method_key(from) not in ranks[{class.name, method.name, method.descriptor}].never,
        {:ok, to} <- [Hierarchy.resolve(hierarchy, interface_method)],
        from_element = method_elements[from],
        to_element = method_elements[to],
        from_element != nil and to_element != nil and from != to,
        not MapSet.member?(linked, {from_element.id, to_element.id}),
        uniq: true,
        do: Link.new("implements", from_element.id, to_element.id, %{"lambda" => true})
  end

  ## Public API

  # The `java` contracts of the artifact's public API (see the technology
  # `java`): an operation for each public or protected method or
  # constructor of a public class, which the method exposes.
  defp api(artifact, classes, java_elements, namespace, module) do
    by_name = Map.new(classes, &{&1.name, &1})
    methods = for %Element{type: "function"} = e <- java_elements, into: %{}, do: {e.key, e}
    exported = exported_packages(module)

    given =
      for class <- classes,
          api_class?(class, by_name),
          method <- class.methods,
          api_method?(class, method),
          element = methods[method_key({class.name, method.name, method.descriptor})],
          element != nil,
          do: {class, method, element.id, element.name}

    given
    |> Parallel.map({artifact, namespace, exported}, fn {class, method, id, name}, known ->
      op = api_operation(class, method, name, known)
      {op, Link.new("exposes", id, op.id)}
    end)
    |> Enum.unzip()
  end

  defp api_operation(class, method, name, {artifact, namespace, exported}) do
    address = Contract.java_address(class.name, method.name, method.descriptor)

    Element.new("operation", artifact.source, Contract.key("java", namespace, address),
      name: api_name(class.name, method.name, name),
      parent: artifact.id,
      layers: ["java"],
      attributes: %{
        "contract" => Contract.attribute("call", "java", namespace, address),
        "java" =>
          compact(%{
            "class" => class.name,
            "method" => method.name,
            "descriptor" => method.descriptor,
            "access" => if("public" in method.access, do: "public", else: "protected"),
            "static" => if("static" in method.access, do: true),
            "deprecated" => if(deprecated?(class) or deprecated?(method), do: true),
            "exported" => exported && MapSet.member?(exported, package_of(class.name))
          })
      }
    )
  end

  # The packages a module exports to all modules; nil without a module.
  defp exported_packages(nil), do: nil

  defp exported_packages(module),
    do: for(%{package: p, to: []} <- module.exports, into: MapSet.new(), do: p)

  # A public class, nested (if at all) only in public classes of the
  # artifact.
  defp api_class?(class, by_name) do
    class.kind != "module" and "public" in class.access and "synthetic" not in class.access and
      case outer_class(class.name, by_name) do
        nil -> true
        outer -> api_class?(by_name[outer], by_name)
      end
  end

  # Public, or protected outside a final class; neither synthetic nor a
  # bridge; no static initializer.
  defp api_method?(class, method) do
    method.name != "<clinit>" and
      ("public" in method.access or
         ("protected" in method.access and "final" not in class.access)) and
      "synthetic" not in method.access and "bridge" not in method.access
  end

  defp deprecated?(member),
    do: Enum.any?(member.annotations, &(&1["type"] == "java.lang.Deprecated"))

  # `Owner.find(String)`, and `new Owner(String)` for a constructor, with
  # the parameters of the method element's name.
  defp api_name(class, method, element_name) do
    simple = ClassName.short(class)
    params = element_name |> String.split("(", parts: 2) |> List.last()

    if method == "<init>",
      do: "new #{simple}(#{params}",
      else: "#{simple}.#{method}(#{params}"
  end

  # The namespace of the artifact's API: its Maven coordinates without
  # version, if it names them.
  defp api_namespace(%{group: g, artifact: a}), do: "#{g}:#{a}"
  defp api_namespace(_coordinates), do: nil

  # The classes, their control flows followed through exceptions (see
  # SdmapJavaArchive.Endings), what each call resolves to, a function
  # that gives the calls of each method (see method_calls/4), and the hierarchy with the inherited
  # methods that calls name (see SdmapJavaArchive.Hierarchy.inherit/2).
  # Only a virtual call can reach a method of a library type that the
  # artifact overrides; any other call of one stays unresolved. An
  # inherited method then resolves to itself.
  defp resolve_calls({classes, forget}, hierarchy, services, {complete?, alone?, apart}) do
    invocations =
      for class <- classes,
          method <- class.methods,
          invocation <- method.invocations,
          do: invocation

    virtual =
      for {ref, kind} <- invocations, kind in [:virtual, :interface], into: MapSet.new(), do: ref

    refs = for {ref, _kind} <- invocations, uniq: true, do: ref
    results = for ref <- refs, do: {ref, Hierarchy.resolve(hierarchy, ref)}

    inherited = for {ref, {:inherited, ref}} <- results, ref in virtual, do: ref

    resolved =
      Map.new(results, fn
        {ref, {:inherited, ref}} -> {ref, if(ref in virtual, do: {:ok, ref}, else: :unresolved)}
        result -> result
      end)

    {{resolved, hierarchy, overriding}, _} =
      apart.(fn ->
        hierarchy = Hierarchy.inherit(hierarchy, inherited)
        {resolved, hierarchy, Hierarchy.overrides(hierarchy)}
      end)

    # Each step makes all classes anew, so the ones before go with it. A map, as in `build/2`.
    %{classes: classes, failures: failures} =
      Enum.reduce(
        [
          &(&1
            |> Switches.name()
            |> Fields.mark()
            |> Endings.apply(resolved, hierarchy, overriding)
            |> Reflection.resolve(services)),
          &(&1
            |> Objects.mark(complete?)
            |> Implied.mark(resolved, hierarchy, overriding)
            |> Quiet.mark(resolved, hierarchy, overriding, alone?))
        ],
        %{classes: classes, forget: forget, failures: []},
        fn step, %{classes: classes, forget: forget, failures: before} ->
          {{made, failures}, forget_made} = apart.(fn -> Unreadable.run(classes, step) end)
          forget.()
          %{classes: made, forget: forget_made, failures: [failures | before]}
        end
      )

    method_calls = fn classes ->
      for class <- classes, method <- class.methods, into: %{} do
        {{class.name, method.name, method.descriptor},
         class.name
         |> method_calls(method, resolved, hierarchy)
         |> without_replaced(method.control_flow, resolved)}
      end
    end

    failures = failures |> Enum.reverse() |> Enum.concat()
    {classes, resolved, method_calls, {hierarchy, overriding}, failures}
  end

  # The calls without those that a proxy takes (see
  # `SdmapJavaArchive.Reflection`), unless another node still makes them.
  defp without_replaced(calls, %{"replaced" => keys, "truncated" => false} = flow, resolved) do
    left = for %{"method" => key} <- flow["nodes"], do: resolved_key(key, resolved)
    gone = Enum.map(keys, &resolved_key(&1, resolved)) -- left
    Enum.reject(calls, fn {{target, _dispatch?}, _rank} -> method_key(target) in gone end)
  end

  defp without_replaced(calls, _flow, _resolved), do: calls

  # The methods a method calls, resolved, each with whether the call may be
  # dispatched to an overriding method, in the order of first occurrence.
  defp method_calls(class, method, resolved, hierarchy) do
    self = {class, method.name, method.descriptor}

    calls =
      for {ref, kind} <- method.invocations,
          {:ok, target} <- [resolved[ref]],
          target != self,
          do: {target, kind in [:virtual, :interface]}

    virtual = for {target, true} <- calls, into: MapSet.new(), do: target

    calls
    |> Enum.map(&elem(&1, 0))
    |> Enum.uniq()
    |> Enum.map(fn target ->
      {target, target in virtual and Hierarchy.overridable?(hierarchy, target)}
    end)
    |> Enum.with_index()
  end

  # The calls of a method that stay unresolved, in the order of first
  # occurrence: each with whether a call of it is virtual and the number of
  # resolved calls before it, its place among the caller's calls links (see
  # SdmapJar.Across).
  defp open_calls(self, method, resolved) do
    {open, _resolved} =
      Enum.reduce(method.invocations, {[], MapSet.new()}, fn {ref, kind}, {open, seen} ->
        case resolved[ref] do
          {:ok, target} when target != self ->
            {open, MapSet.put(seen, target)}

          :unresolved ->
            {[{ref, kind in [:virtual, :interface], MapSet.size(seen)} | open], seen}

          _ ->
            {open, seen}
        end
      end)

    virtual = for {ref, true, _before} <- open, into: MapSet.new(), do: ref

    for {ref, _virtual?, before} <- open |> Enum.reverse() |> Enum.uniq_by(&elem(&1, 0)),
        do: {ref, MapSet.member?(virtual, ref), before}
  end

  # The control flow with each call naming the method it resolves to, as
  # its calls link does, and `dispatch: true` where that link has it: also
  # for a method reference, which stands for a call of the method it
  # names. A lambda body is never overridable, so it never has it.
  defp resolve_flow(%{"nodes" => nodes} = flow, resolved, calls) do
    dispatched = for {{target, true}, _rank} <- calls, into: MapSet.new(), do: method_key(target)
    %{flow | "nodes" => Enum.map(nodes, &resolve_node(&1, resolved, dispatched))}
  end

  defp resolve_flow(flow, _resolved, _calls), do: flow

  # They are for `SdmapJar.Kept` and `SdmapJavaArchive.Endings` only: the
  # map does not have them, nor what is for `SdmapReach.Escapes` and
  # `SdmapReach.Errors`: `thrown`, and the classes of the JDK that the method creates
  # objects of, those of a common exception with the classes above (`platform`).
  defp without_helpers(nil), do: nil

  defp without_helpers(flow) do
    platform =
      for %{"kind" => "create", "class" => "java." <> _ = class} <- flow["nodes"],
          into: %{},
          do: {class, above(Exceptions.super(class)) || []}

    flow
    |> Map.drop(["replaced", "static_writes", "statics", "tested"])
    |> Map.update!("nodes", fn nodes -> Enum.map(nodes, &Map.delete(&1, "dropped")) end)
    |> then(&if platform == %{}, do: &1, else: Map.put(&1, "platform", platform))
  end

  defp resolve_node(%{"kind" => "call", "method" => key} = node, resolved, dispatched) do
    target = resolved_key(key, resolved)
    node = Map.put(node, "method", target)

    if MapSet.member?(dispatched, target),
      do: Map.put(node, "dispatch", true) |> receiver(key, target),
      else: node
  end

  defp resolve_node(node, _resolved, _dispatched), do: node

  defp resolved_key(key, resolved) do
    with [class, rest] <- String.split(key, "#", parts: 2),
         [name, args] <- String.split(rest, "(", parts: 2),
         {:ok, target} <- Map.get(resolved, {class, name, "(" <> args}) do
      method_key(target)
    else
      _ -> key
    end
  end

  # A dispatched call names the class of the object it is made on, its
  # `receiver`, where that is not the class of the method it resolves to:
  # only methods of that class or below can run.
  defp receiver(node, key, target) do
    case {String.split(key, "#", parts: 2), String.split(target, "#", parts: 2)} do
      {[named, _], [resolved, _]} when named != resolved -> Map.put(node, "receiver", named)
      _ -> node
    end
  end

  defp method_key({class, name, descriptor}), do: "#{class}##{name}#{descriptor}"

  defp via_attributes([]), do: %{}
  defp via_attributes(classes), do: %{"via" => classes}

  defp ambiguous_call({class, name, descriptor}, candidates, loc) do
    Diagnostic.warning(
      :ambiguous_call,
      "a call of #{class}##{name}#{descriptor} resolves to several default methods: " <>
        Enum.map_join(candidates, ", ", fn {c, _, _} -> c end),
      Map.put(loc, "method", "#{class}##{name}#{descriptor}")
    )
  end

  # Where code could not be read or was cut, and what a library may call that is not in the map.
  defp not_known(classes, failures, loc) do
    failures = Enum.uniq_by(failures, & &1.code)
    class_of = &(&1.code |> String.split("#") |> hd())
    failed = for f <- failures, do: Unreadable.error(f, loc.(class_of.(f)))
    known = MapSet.new(failures, & &1.code)

    cut =
      for class <- classes,
          class.name not in known,
          %{control_flow: %{"truncated" => true} = flow} = method <- class.methods,
          method_key({class.name, method.name, method.descriptor}) not in known,
          do: truncated_flow(class, method, length(flow["nodes"]), loc.(class.name))

    called_back =
      for %{called_back: back} = class <- classes,
          do: unknown_caller(class.name, back, loc.(class.name))

    failed ++ cut ++ called_back
  end

  defp truncated_flow(class, method, count, loc) do
    key = method_key({class.name, method.name, method.descriptor})

    Diagnostic.warning(
      :truncated_control_flow,
      "#{key} has too many steps: its control flow has only the first #{count}",
      Map.put(loc, "method", key)
    )
  end

  defp unknown_caller(class, %{types: types, methods: methods}, loc) do
    [{_, name, descriptor} | _] = methods

    Diagnostic.warning(
      :unknown_caller,
      "#{class} is a #{Enum.join(types, ", ")}, which is not in the map: whether and when " <>
        "that library calls #{Enum.map_join(methods, ", ", &elem(&1, 1))} is not known",
      Map.put(loc, "method", method_key({class, name, descriptor}))
    )
  end

  defp package_key(""), do: "(default package)"
  defp package_key(pkg), do: pkg

  # The types that the classes which could not be read are below.
  defp above_unread(unread, by_name) do
    unread
    |> Enum.map(&Element.new("unit", &1.source, &1.name, attributes: &1.attributes))
    |> SdmapReach.Unread.below(fn name ->
      case by_name[name] do
        %{super: super, interfaces: interfaces} -> [super | interfaces]
        _ -> []
      end
    end)
  end

  # A class whose file cannot be read: the map has its name, why the rest is missing, and what
  # it extends, if known.
  defp unread_element(%{source: source, name: key} = class, by_name, places) do
    {parent, name} = place_of(source, key, by_name, places)

    Element.new("unit", source, key,
      name: name,
      parent: parent,
      layers: ["java"],
      attributes: class.attributes
    )
  end

  # The element that a class is in, and its name there.
  defp place_of(source, name, by_name, {homes, packages}) do
    case outer_class(name, by_name) do
      nil ->
        {packages[{source, package_of(name)}].id, name |> String.split(".") |> List.last()}

      outer ->
        {SdmapSpec.Id.element_id("unit", homes[outer], outer),
         String.replace_prefix(name, outer <> "$", "")}
    end
  end

  defp class_element(source, class, by_name, places, constants) do
    {parent, name} = place_of(source, class.name, by_name, places)
    name = constants[class.name] || name

    Element.new("unit", source, class.name,
      name: name,
      parent: parent,
      layers: ["java"],
      attributes:
        compact(%{
          "kind" => class.kind,
          "access" => class.access,
          "super" => class.super,
          "above" => above(class.super),
          "interfaces" => class.interfaces,
          "type_parameters" => type_parameters(class),
          "generic_super" => generic_super(class),
          "generic_interfaces" => generic_interfaces(class),
          "annotations" => class.annotations,
          "source_file" => class.source_file,
          "major_version" => class.major_version,
          "fields" => Enum.map(class.fields, &field_json/1)
        })
    )
  end

  # The class and those above it if it is a common exception of the JDK, for
  # `SdmapReach.Escapes`.
  defp above("java.lang.Throwable" = class), do: [class]

  defp above(class) do
    if class != nil and Exceptions.super(class) != nil,
      do: Exceptions.lineage(class, fn _class -> nil end)
  end

  defp type_parameters(%{signature: %{type_parameters: [_ | _] = names}}), do: names
  defp type_parameters(_class), do: nil

  # The generic forms, only where they say more than the erased ones.
  defp generic_super(%{signature: %{super: super}, super: erased}) when super != erased,
    do: super

  defp generic_super(_class), do: nil

  defp generic_interfaces(%{signature: %{interfaces: generic}, interfaces: erased})
       when generic != erased,
       do: generic

  defp generic_interfaces(_class), do: nil

  # The longest prefix before a `$` that names another class of the artifact.
  # A `$` at the end is part of the name: Scala compiles the object next to
  # the class `Order` to `Order$`, which is no class within `Order`.
  defp outer_class(name, by_name) do
    parts = name |> String.trim_trailing("$") |> String.split("$")

    (length(parts) - 1)..1//-1
    |> Enum.map(&Enum.join(Enum.take(parts, &1), "$"))
    |> Enum.find(&Map.has_key?(by_name, &1))
  end

  defp field_json(field) do
    type =
      case Descriptor.field(field.descriptor) do
        {:ok, type} -> type
        :error -> field.descriptor
      end

    compact(%{
      "name" => field.name,
      "type" => type,
      "generic_type" => if(field.signature != type, do: field.signature),
      "access" => field.access,
      "annotations" => field.annotations,
      "objects" => field[:objects]
    })
  end

  # The enum constant that each class body of an enum constant stands for
  # (javac names it like `Op$1`): the static initializer creates the
  # constants in the order the enum declares them, each as its enum or as
  # its class body. Without a control flow, or if the two do not match up,
  # none.
  defp enum_constants(classes) do
    for %{kind: "enum", name: enum} = class <- classes,
        init = Enum.find(class.methods, &(&1.name == "<clinit>")),
        %{"nodes" => nodes} <- [init && init.control_flow],
        names = for(f <- class.fields, "enum" in f.access, do: f.name),
        created =
          nodes
          |> Enum.filter(&(&1["kind"] == "create" and enum_body?(&1["class"], enum)))
          |> Enum.take(length(names)),
        length(created) == length(names),
        {%{"class" => body}, name} <- Enum.zip(created, names),
        body != enum,
        into: %{},
        do: {body, name}
  end

  defp enum_body?(class, enum),
    do: class == enum or Regex.match?(~r/\A\$[0-9]+\z/, String.replace_prefix(class, enum, ""))

  # The external types that calls name, in the library that holds them.
  defp external_elements(resolved, hierarchy, bundled) do
    external = Hierarchy.external(hierarchy)

    called =
      for {_ref, {:ok, {class, _, _}}} <- resolved,
          is_map_key(external, class),
          uniq: true,
          do: class

    for class <- called,
        kind = external[class],
        into: %{},
        do: {class, external_element(class, kind, bundled[class])}
  end

  # A type of a bundled library that classes of the artifact extend or
  # implement and that calls name (see SdmapJavaArchive.Hierarchy.new/2):
  # only its name and kind, in the library; its methods are inherited ones.
  defp external_element(class, kind, library) do
    Element.new("unit", library.source, class,
      name: class |> String.split(".") |> List.last(),
      parent: library.id,
      layers: ["java"],
      attributes: %{"kind" => kind}
    )
  end

  defp method_element(class, method, {class_elements, injected}, chains) do
    element = declared_element(class, method, class_elements)
    {params, returns} = signature(method.descriptor)

    code =
      compact(%{
        "injected" => Injected.parameters(injected, element.key, length(params)),
        "fluent" => fluent(method, chains),
        "control_flow" => Answers.mark(method, class, returns),
        "steps" => steps(method.control_flow)
      })

    %{element | attributes: element.attributes |> Map.delete("control_flow") |> Map.merge(code)}
  end

  # A method as its class declares it, with its code as it is.
  defp declared_element(class, method, class_elements) do
    {params, returns} = signature(method.descriptor)

    parent = class_elements[class.name]

    Element.new("function", parent.source, "#{class.name}##{method.name}#{method.descriptor}",
      name: method_name(class.name, method.name, params),
      parent: parent.id,
      layers: ["java"],
      attributes:
        compact(%{
          "kind" => function_kind(method.name),
          "descriptor" => method.descriptor,
          "parameters" => params,
          "returns" => returns,
          "generic_parameters" => generic_parameters(method.signature, params),
          "generic_returns" => generic_returns(method.signature, returns),
          "parameter_names" => method.parameter_names,
          "access" => method.access,
          "annotations" => method.annotations,
          "parameter_annotations" =>
            if(Enum.all?(method.parameter_annotations, &(&1 == [])),
              do: nil,
              else: method.parameter_annotations
            ),
          "property" => property(method.property),
          "stores" => stores(method),
          "control_flow" => method.control_flow
        })
    )
  end

  # A method that a class inherits from a library type and that a call
  # names (see SdmapJavaArchive.Hierarchy.inherit/2): no access flags or
  # code, since the library is not in the map, but the types it may come
  # from.
  defp inherited_element(class, method, types, class_elements) do
    {params, returns} = signature(method.descriptor)

    parent = class_elements[class.name]

    Element.new("function", parent.source, "#{class.name}##{method.name}#{method.descriptor}",
      name: method_name(class.name, method.name, params),
      parent: parent.id,
      layers: ["java"],
      attributes: %{
        "kind" => function_kind(method.name),
        "descriptor" => method.descriptor,
        "parameters" => params,
        "returns" => returns,
        "inherited" => types
      }
    )
  end

  defp steps(flow) do
    case SdmapJavaArchive.Steps.of(flow) do
      [] -> nil
      steps -> steps
    end
  end

  defp function_kind("<init>"), do: "constructor"
  defp function_kind("<clinit>"), do: "static_initializer"
  defp function_kind(_name), do: "method"

  # The generic forms, only where they say more than the erased ones. The
  # signature of a constructor of an inner class or enum leaves out the
  # parameters javac adds; its types do not line up with the descriptor's.
  defp generic_parameters(%{parameters: generic}, erased)
       when length(generic) == length(erased) and generic != erased,
       do: generic

  defp generic_parameters(_signature, _erased), do: nil

  defp generic_returns(%{returns: generic}, erased) when generic != erased, do: generic
  defp generic_returns(_signature, _erased), do: nil

  defp signature(descriptor) do
    case Descriptor.method(descriptor) do
      {:ok, result} -> result
      :error -> {[], "?"}
    end
  end

  # A plain getter or setter of a field of its own class (see
  # SdmapJavaArchive.ClassFile).
  defp property({:read, field}), do: %{"name" => field, "access" => "read"}
  defp property({:write, field}), do: %{"name" => field, "access" => "write"}
  defp property(_other), do: nil

  # A fluent setter: a plain one (see SdmapJavaArchive.ClassFile), one
  # that returns `self()` where every method that can run for it returns
  # `this`, or one that adds an element.
  defp fluent(%{property: {:fluent, field}}, _chains), do: %{"name" => field}

  defp fluent(%{chain: {:set, field, self}}, chains),
    do: if(returns_this(self, chains, 0) == :yes, do: %{"name" => field})

  defp fluent(%{chain: {:add, field}}, _chains), do: %{"name" => field, "adds" => true}
  defp fluent(_method, _chains), do: nil

  # What the analyzer needs to tell whether a method returns `this`: the
  # methods of the own classes and, for each, the methods that override
  # or implement it.
  defp chains(classes, overriding) do
    methods =
      for class <- classes, method <- class.methods, into: %{} do
        {{class.name, method.name, method.descriptor}, method}
      end

    %{methods: methods, overriders: Enum.group_by(overriding, &elem(&1, 1), &elem(&1, 0))}
  end

  # Whether a method returns `this` (`:yes`), may return anything else
  # (`:no`), or has no code that could run (`:none`): its own code and
  # that of every method overriding it count.
  defp returns_this(_ref, _chains, depth) when depth > 16, do: :no

  defp returns_this(ref, chains, depth) do
    found = [
      own_return(chains.methods[ref], chains, depth)
      | Enum.map(Map.get(chains.overriders, ref, []), &returns_this(&1, chains, depth + 1))
    ]

    cond do
      :no in found -> :no
      :yes in found -> :yes
      true -> :none
    end
  end

  # What a method's own code returns, by the same answers.
  defp own_return(nil, _chains, _depth), do: :no
  defp own_return(%{chain: :self}, _chains, _depth), do: :yes

  defp own_return(%{chain: {:self, next}}, chains, depth),
    do: if(returns_this(next, chains, depth + 1) == :yes, do: :yes, else: :no)

  defp own_return(%{access: access}, _chains, _depth),
    do: if("abstract" in access, do: :none, else: :no)

  # The parameters a constructor stores, as they are, in fields of its
  # class.
  defp stores(%{name: "<init>", parameter_fields: [_ | _] = fields}),
    do: for({index, name} <- fields, do: %{"parameter" => index, "name" => name})

  defp stores(_method), do: nil

  defp method_name(_class, "<clinit>", _params), do: "static initializer"

  defp method_name(class, name, params) do
    name = if name == "<init>", do: class |> String.split(".") |> List.last(), else: name
    "#{Weaving.source_name(name)}(#{Enum.map_join(params, ", ", &simple_type/1)})"
  end

  defp simple_type(type), do: type |> String.split(".") |> List.last()
end
