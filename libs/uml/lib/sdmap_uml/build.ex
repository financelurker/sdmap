# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Build do
  @moduledoc """
  Turns the elements and links of a map into nested UML diagrams.

  Each artifact becomes a «component». Inside it:

    * **HTTP API**: an «interface» with the HTTP operations the artifact
      serves (`operation` elements with an `exposes` link) as operations, the
      component's provided interface; served operations of other
      technologies get an interface each beside it (**gRPC API**, **CLI**
      with the commands of a command line by their words, else
      "<technology> API"); the public API of code (`java` and `beam`
      contracts) is not drawn, since the classes and modules show their
      public methods and functions
    * **Code**: a package diagram of the Java packages, nested by name,
      each a diagram of its classes (fields as attributes, methods as
      operations) and the packages below it; a path that holds nothing but
      one path below it is merged with it (`com.example.utils`)
    * **Database**: the `dataset` elements that are not files, as tables
      with their columns, in a package per schema file if there are several,
      a required interface of the component
    * **Configuration**: a «properties» class with the keys as attributes
      (with the profiles that define them, those that require them from the
      environment, and whether they are secret), a required interface of
      the component
    * **Environment**: the `config_source` contracts the environment
      provides (environment variables, files, system properties; not
      command-line arguments) as attributes of an «interface», the
      component's required interface to its environment
    * **Templates**, **Resources**: packages per folder with «artifact»
      nodes (templates and the resource files bundled with the artifact),
      merged like Java packages (`src/main/resources`)
    * **Jobs**: a «scheduled» class with the triggers that are not file
      triggers as operations
    * **Files**: the files and folders (`dataset` elements of the
      technology `file`) the artifact reads or writes, as members of an
      «interface» in the compartments `read`, `write` and `read/write`
      (and `unused` for those it uses neither way), each by its path and
      the patterns of the files in a folder; a required interface of the
      component, like the Database
    * **File triggers**: the folders whose arriving files start the
      artifact (`trigger` elements of the technology `file`), as members
      of an «interface»; a provided interface of the component, like the
      Consumed events
    * **gRPC messages** (and other data types, a package per technology):
      the `data_type` elements as classes, with their kind (`message`,
      `enum`) as stereotype and their fields or values as attributes,
      by file and name and packed (see `SdmapUml.Node`)
    * **Libraries**: a package of «library» nodes; a library with
      namespaces of its own, such as an application of an OTP release,
      holds its code, nested by the names of its namespaces, its data
      types, and its resource files as **Resources**, by their names (their
      paths in the library) below the folder that all of them share; the libraries
      that Erlang/OTP and Elixir ship (`otp: true`) are a group of their
      own, "Erlang/OTP and Elixir"
    * **Events**: the `channel` elements inside the artifact (whose
      namespace is the artifact, such as Spring application events) that
      nothing publishes or listens to, as «artifact» nodes with their
      technology as stereotype; the others show as `:event` edges and as
      contracts of the beans that publish or listen to them, the event of
      each application apart where several have one of the same class
    * **Emitted events**: the other channels the artifact publishes (and
      those it neither publishes nor listens to, under `unused`) as
      members of an «interface», the same channel in several namespaces
      once; a required interface of the component (publishing is something
      the component needs from its environment)
    * **Consumed events**: the other channels the artifact listens to, as
      members of an «interface» in the compartment `listen`; a provided
      interface of the component (what it receives starts it, as a request
      to its HTTP API does). A channel the artifact both publishes and
      listens to is in both
    * **Other**: elements of types this module does not know
    * **Web**, **gRPC**, **Services**, **Persistence**, **Setup**, **Components**:
      the map's components (such as Spring beans), framed by their
      stereotypes (`controller`, `grpc_service`, `service`, `repository`, `configuration`
      and similar words; anything else under Components). They appear
      where a view shows them (see `SdmapUml.View`). Inside **Setup**, the
      setup of each technology (the children of the component with key
      `setup`, such as "gRPC") is a frame of its own, with a box for each
      thing it builds: its `setup.kind` as stereotype and its other
      `setup` members as attributes.

  The groups of components carry the row of the component diagram they
  belong in (`row` in `SdmapUml.Node`): Web, gRPC and Jobs are `:entry`,
  Services and Components `:core`, Persistence `:data`; all other groups
  have none and are laid out as supporting tiles below the rows.

  Only groups that have content appear. Relationships come from the map's
  links (except `overrides` and `implements`, which the classes' relationships already
  show) and from classes' super classes and interfaces. A link is drawn in
  the innermost diagram that contains both of its ends, between the two
  nodes there that contain them; links of the same kind between the same
  two nodes are merged into one edge. A link inside a single node (such as
  a call between two methods of one class) is not drawn. A link to a
  channel is drawn to the interface that lists it: a `listens` link to
  Consumed events, any other to Emitted events. A channel inside the artifact
  (such as a Spring application event) also yields an edge of kind
  `:event` from each method that publishes it to each method that listens
  to it, labelled with the channel's name.

  Each interface of a component knows who uses each of its entries
  (`users` in `SdmapUml.Node`): the elements of the full map that serve,
  publish, listen on, request, read or write it, or read or require a
  value, by the way that fits the interface (Emitted events are used by
  what publishes, Consumed events by what listens), and for a class also
  the components that represent it.

  Stereotypes come from the class kind (`interface`, `enum`, `record`,
  `annotation`) and from any element attribute holding a map with a list
  `stereotypes` (as framework analyzers add them); method roles likewise
  from a list `roles`. No framework is known by name.
  """

  alias SdmapReach.CallTargets
  alias SdmapSdk.ClassName
  alias SdmapUml.{Edge, Member, Names, Node}

  @link_labels %{
    "calls" => "call",
    "references" => "use",
    "injects" => "inject",
    "reads_config" => "read",
    "renders" => "render",
    "handles" => "handle",
    "intercepts" => "intercept",
    "depends_on" => "depends on"
  }

  # The links by which code uses an entry of an interface: serves,
  # handles, listens on, publishes to, requests, reads or writes it, or
  # reads or requires a value.
  @use_links [
    "exposes",
    "handles",
    "listens",
    "publishes",
    "requests",
    "reads",
    "writes",
    "reads_config",
    "requires"
  ]

  # The links that do not use an entry of a provided interface (what
  # starts the component: requesting it or publishing to it is using
  # someone else's) and of a required one (what the component needs:
  # serving it or listening on it is being started by it).
  @not_used_by %{
    provided: ["requests", "publishes"],
    required: ["exposes", "handles", "listens"]
  }

  # The realization links that make a method an entry of its bean.
  @entry_links ["exposes", "handles", "listens"]

  @typedoc "The elements and links of a map, and what its calls run."
  @type full ::
          {[SdmapSdk.Element.t()], [SdmapSdk.Link.t()]}
          | {[SdmapSdk.Element.t()], [SdmapSdk.Link.t()], CallTargets.t() | nil}

  @doc """
  The UML root nodes of the map: one per root element, sorted by name and
  id.

  `full` is the map before it was projected onto a view (see
  `SdmapUml.View`), if it was: the elements and links that components (such
  as Spring beans) take their contracts, public operations and
  behaviours from (see `SdmapUml.Node`), with what the calls of the map
  run if the caller has it. Without it, components show only their
  name and stereotypes.
  """
  @spec build(
          [SdmapSdk.Element.t()],
          [SdmapSdk.Link.t()],
          full() | nil
        ) ::
          [Node.t()]
  def build(elements, links, full \\ nil) do
    links = to_types(links, SdmapUml.Aspects.at_types(elements))
    by_id = Map.new(elements, &{&1.id, &1})
    children = Enum.group_by(elements, & &1.parent)
    full = full_context(full)

    # Operations the map serves, as opposed to those it only requests.
    served = for l <- links, l.type == "exposes", into: MapSet.new(), do: l.to

    # How the map uses each channel: publishes to it, listens on it, or
    # both; and each file: reads it, writes it, or both.
    directions =
      links
      |> Enum.filter(&(&1.type in ["publishes", "listens", "reads", "writes"]))
      |> Enum.group_by(& &1.to, & &1.type)
      |> Map.new(fn {id, types} -> {id, types |> Enum.uniq() |> Enum.sort()} end)

    roots =
      children
      |> Map.get(nil, [])
      |> Enum.sort_by(&{&1.name, &1.id})
      |> Enum.map(&root(&1, children, full, {served, directions}))
      |> Enum.map(&without_used_others(&1, full))

    owners = owners(roots)
    relations = relations(elements, by_id, links) ++ events_between(elements, by_id, links)

    listened = listened(roots)

    entry_users = entry_users(links, full, elements)

    types = event_types(elements, roots)

    roots
    |> Enum.map(&add_edges(&1, owners, listened, relations, types))
    |> Enum.map(&with_layers/1)
    |> Enum.map(&with_users(&1, entry_users))
    |> Enum.map(&told_apart(&1, by_id))
  end

  # Classes and components of the same name in one diagram get as much of
  # their whole name as tells them apart.
  defp told_apart(%Node{children: []} = node, _by_id), do: node

  defp told_apart(node, by_id) do
    names = fn child ->
      case by_id[child.element] do
        %{type: type} = e when type in ["unit", "component"] ->
          [child.name | tl(Names.of_class(e))]

        _ ->
          [child.name]
      end
    end

    children = Names.apart(node.children, names, &%{&1 | name: &2})
    %{node | children: Enum.map(children, &told_apart(&1, by_id))}
  end

  ## Roots

  defp root(%{type: "artifact"} = artifact, children, full, {served, directions}) do
    kids = Map.get(children, artifact.id, [])
    of = fn type -> kids |> Enum.filter(&(&1.type == type)) |> Enum.sort_by(&{&1.key, &1.id}) end
    base = artifact.id
    {code_api, operations} = Enum.split_with(of.("operation"), &api?/1)
    api = Enum.filter(operations, &MapSet.member?(served, &1.id))
    api_ids = MapSet.new(api ++ code_api, & &1.id)
    {files, datasets} = Enum.split_with(of.("dataset"), &file?/1)
    {file_triggers, triggers} = Enum.split_with(of.("trigger"), &file?/1)

    groups =
      apis(base, api) ++
        components(base, of.("component"), full, children) ++
        data_types(base, of.("data_type")) ++
        [
          code(base, of.("namespace"), children),
          database(base, datasets),
          configuration(base, of.("config_property")),
          environment(base, of.("config_source")),
          folders(base <> "/templates", "Templates", of.("template"), "templates/", :template),
          jobs(base, triggers),
          folders(base <> "/resources", "Resources", of.("resource_file"), "", :file),
          libraries(base, of.("library"), children),
          events(base, of.("channel"), artifact, directions),
          other(
            base,
            Enum.reject(kids, &(&1.type in known_types() or MapSet.member?(api_ids, &1.id)))
          )
        ] ++
        events_apis(base, of.("channel"), artifact, directions) ++
        files_apis(base, files, file_triggers, directions)

    %Node{
      id: artifact.id,
      element: artifact.id,
      kind: :component,
      name: artifact.name,
      layers: artifact.layers,
      children: Enum.reject(groups, &is_nil/1)
    }
  end

  defp root(element, children, _full, _uses) do
    %Node{
      id: element.id,
      element: element.id,
      kind: :package,
      name: element.name,
      layers: element.layers,
      children:
        children
        |> Map.get(element.id, [])
        |> Enum.sort_by(&{&1.name, &1.id})
        |> Enum.map(&plain/1)
    }
  end

  # A contract of the API of code (`java`, `beam`), which the functions show.
  defp api?(e), do: SdmapSpec.Contract.api?(get_in(e.attributes, ["contract", "technology"]))

  defp file?(e), do: get_in(e.attributes, ["contract", "technology"]) == "file"

  defp known_types,
    do:
      ~w(namespace dataset config_property config_source template trigger resource_file library component data_type channel)

  defp plain(element) do
    %Node{
      id: element.id,
      element: element.id,
      kind: :artifact,
      name: contract_name(element),
      layers: element.layers
    }
  end

  defp group(_id, _name, _kind, [], _opts), do: nil

  defp group(id, name, kind, children, opts) do
    struct!(%Node{id: id, kind: kind, name: name, children: children}, opts)
  end

  ## APIs

  # One provided interface per technology of the served operations: "HTTP
  # API" first, whose operations have a path, then the others by
  # technology, each named by what its operations are `shown_in`.
  defp apis(base, operations) do
    operations
    |> Enum.group_by(&(contract_technology(&1) || "operation"))
    |> Enum.sort_by(fn {technology, ops} -> {not paths?(ops), technology} end)
    |> Enum.map(fn {technology, ops} ->
      name = shown_in(ops) || technology <> " API"
      if paths?(ops), do: api(base, name, ops), else: technology_api(base, technology, name, ops)
    end)
  end

  defp paths?(ops), do: Enum.any?(ops, &is_binary(own(&1)["path"]))

  # The members that the technology of a contract defines (such as `http`
  # of `http`), by the attribute named after it.
  defp own(element) do
    case element.attributes[contract_technology(element)] do
      %{} = own -> own
      _ -> %{}
    end
  end

  defp contract_technology(element),
    do: get_in(element.attributes, ["contract", "technology"])

  # The name of the group that analyzers want elements shown in, if any.
  defp shown_in(elements) do
    elements
    |> Enum.map(& &1.attributes["shown_in"])
    |> Enum.filter(&is_binary/1)
    |> Enum.min(fn -> nil end)
  end

  defp technology_api(base, technology, name, ops) do
    %Node{
      id: base <> "/api/" <> technology,
      kind: :interface,
      name: name,
      stereotypes: ["interface"],
      port: :provided,
      operations: ops |> one_per_name() |> Enum.sort_by(&{&1.name, &1.key}) |> short_members(),
      layers: layers_of(ops)
    }
  end

  # The same operation in several namespaces is one entry, the first of
  # them by id (see `same_operations/1`).
  defp one_per_name(ops) do
    same = same_operations(ops)
    Enum.reject(ops, &is_map_key(same, &1.id))
  end

  # What intercepts an interceptor that a framework provides for a type leads
  # to the type.
  defp to_types(links, types) when types == %{}, do: links

  defp to_types(links, types) do
    links
    |> Enum.map(fn
      %{type: "intercepts", from: from, to: to} = l when not is_map_key(types, from) ->
        %{l | to: Map.get(types, to, to)}

      l ->
        l
    end)
    |> Enum.sort_by(&SdmapSdk.Link.sort_key/1)
    |> Enum.dedup_by(&SdmapSdk.Link.sort_key/1)
  end

  # Operations by their names (see `contract_name/1`), unless two of them
  # would then share a name: those show what tells them apart, the address
  # of a method that is named without the package of its service
  # (`io.sdmap.greeter.v1.Greeter/Chat` for `Greeter/Chat`), else the
  # full name.
  defp short_members(ops) do
    counts = Enum.frequencies_by(ops, &contract_name/1)

    for e <- ops do
      short = contract_name(e)
      full = if is_binary(e.attributes["short_name"]), do: contract_address(e), else: e.name
      %Member{element: e.id, name: if(counts[short] == 1, do: short, else: full)}
    end
  end

  defp api(base, name, endpoints) do
    ops =
      for e <-
            Enum.sort_by(
              endpoints,
              &{own(&1)["path"], own(&1)["method"], &1.key}
            ) do
        %Member{
          element: e.id,
          name: e.name,
          properties:
            Enum.map(Map.get(own(e), "produces", []), &("produces " <> &1)) ++
              Enum.map(Map.get(own(e), "consumes", []), &("consumes " <> &1))
        }
      end

    %Node{
      id: base <> "/api",
      kind: :interface,
      name: name,
      stereotypes: ["interface"],
      port: :provided,
      operations: ops,
      layers: layers_of(endpoints)
    }
  end

  ## Components

  # Frames of components by stereotype: the first frame that names one of
  # a component's stereotypes holds it, the last one all others. The words
  # are those frameworks commonly use; no framework is named. Of the
  # others, a component with `behaviours` (one that represents a module of
  # an OTP release) lies in a frame of its first stereotype instead, before
  # these frames, and one with `shown_in` (such as a gRPC service) in a
  # frame of that name after "Web".
  @frames [
    {"web", "Web", ~w(controller rest_controller controller_advice)},
    {"services", "Services", ~w(service)},
    {"persistence", "Persistence", ~w(repository)},
    {"setup", "Setup", ~w(application configuration configuration_properties)},
    {"components", "Components", nil}
  ]

  # The row of the component diagram that each frame lies in (see
  # `SdmapUml.Node`); the others lie in the support row.
  @rows %{
    "web" => :entry,
    "services" => :core,
    "components" => :core,
    "persistence" => :data
  }

  defp components(_base, [], _full, _children), do: []

  defp components(base, components, full, children) do
    # The setup of the artifact (key `setup`) is no box: its technologies'
    # setups become frames inside "Setup", each with what it builds.
    {setups, components} = Enum.split_with(components, &(&1.key == "setup"))
    setup_frames = setup_frames(base, setups, full, children)

    framed =
      Enum.group_by(components, fn c ->
        stereotypes = Map.get(c.attributes, "stereotypes", [])

        @frames
        |> Enum.find_value(fn {key, _, words} ->
          (words == nil or Enum.any?(stereotypes, &(&1 in words))) && key
        end)
        |> behaviour_frame(c, stereotypes)
        |> shown_frame(c)
      end)

    behaviour_frames =
      for "behaviour-" <> stereotype = key <- framed |> Map.keys() |> Enum.sort(),
          do: {key, plural(stereotype), nil}

    shown_frames =
      for {:shown, name} = key <- framed |> Map.keys() |> Enum.sort(), do: {key, name, nil}

    [web | frames] = @frames

    for {key, name, _} <- behaviour_frames ++ [web | shown_frames] ++ frames,
        members = Map.get(framed, key, []),
        extra = if(key == "setup", do: setup_frames, else: []),
        members != [] or extra != [] do
      nodes = for c <- Enum.sort_by(members, &{&1.name, &1.id}), do: component(c, full)
      {id, row} = frame_place(key)
      group(base <> "/components/" <> id, name, :package, nodes ++ extra, row: row)
    end
  end

  defp component(c, full) do
    stereotypes = c.attributes |> Map.get("stereotypes", []) |> List.wrap()
    %{representer(c, full) | stereotypes: Enum.filter(stereotypes, &is_binary/1)}
  end

  defp frame_place({:shown, name}), do: {String.downcase(name), :entry}
  defp frame_place(key), do: {key, @rows[key]}

  # The frame of a component with `behaviours` that no frame names: the
  # one of its first stereotype, such as "Analyzers" for `analyzer`.
  defp behaviour_frame("components", %{attributes: %{"behaviours" => [_ | _]}}, [first | _])
       when is_binary(first),
       do: "behaviour-" <> first

  defp behaviour_frame(key, _component, _stereotypes), do: key

  defp shown_frame(_key, %{attributes: %{"shown_in" => name}}) when is_binary(name),
    do: {:shown, name}

  defp shown_frame(key, _component), do: key

  # "Analyzers" for `analyzer`, "Gen servers" for `gen_server`.
  defp plural(stereotype) do
    words = String.replace(stereotype, "_", " ")

    plural =
      cond do
        String.ends_with?(words, ["s", "x", "z", "ch", "sh"]) -> words <> "es"
        String.match?(words, ~r/[^aeiou]y$/) -> String.slice(words, 0..-2//1) <> "ies"
        true -> words <> "s"
      end

    String.capitalize(plural)
  end

  # A frame for each technology's setup (key `setup <technology>`) with a
  # box for each thing it builds: its kind (`setup.kind`) as stereotype and
  # its other `setup` members as attributes, before what it represents.
  defp setup_frames(base, setups, full, children) do
    for setup <- setups,
        tech <- children |> Map.get(setup.id, []) |> Enum.sort_by(&{&1.name, &1.id}),
        tech.type == "component",
        things = Enum.filter(Map.get(children, tech.id, []), &(&1.type == "component")),
        things != [] do
      nodes = for c <- Enum.sort_by(things, &{&1.name, &1.id}), do: setup_node(c, full)

      group(base <> "/components/setup/" <> tech.id, tech.name, :package, nodes,
        element: tech.id,
        layers: tech.layers
      )
    end
  end

  defp setup_node(c, full) do
    {kind, members} = Map.pop(setup_of(c), "kind")
    node = if kind == "descriptors", do: generated_node(c, full), else: representer(c, full)

    configured =
      for {k, v} <- Enum.sort(members),
          is_binary(v) or is_number(v),
          do: %Member{name: "#{k} #{v}"}

    %{
      node
      | stereotypes: if(is_binary(kind), do: [kind], else: []),
        attributes: configured ++ node.attributes
    }
  end

  # Generated code (kind `descriptors`) has no behaviour worth a box: the
  # node lists the classes it stands for by name.
  defp generated_node(c, full) do
    classes =
      for id <- Map.get(full.represents, c.id, []),
          e = full.by_id[id],
          e != nil,
          do: %Member{element: e.id, name: e.name}

    %Node{
      id: c.id,
      element: c.id,
      kind: :class,
      name: c.name,
      layers: c.layers,
      representer: true,
      attributes: Enum.sort_by(classes, &{&1.name, &1.element})
    }
  end

  defp setup_of(c) do
    case c.attributes["setup"] do
      %{} = setup -> setup
      _ -> %{}
    end
  end

  ## Representers

  # The full map, indexed: what representers take their contents from.
  defp full_context(nil), do: nil

  defp full_context({elements, links}),
    do: full_context({elements, links, nil})

  defp full_context({elements, links, targets}) do
    by_id = Map.new(elements, &{&1.id, &1})

    uses =
      for(
        {type, _} <- SdmapSpec.Contract.realization_links(),
        l <- links,
        l.type == type,
        Map.has_key?(by_id, l.from) and Map.has_key?(by_id, l.to),
        not api?(by_id[l.to]),
        do: {l.from, {type, l.to}}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {m, list} -> {m, list |> Enum.uniq() |> Enum.sort()} end)

    targets = targets || CallTargets.find(elements, links)
    implementations = CallTargets.implementations(targets, by_id)
    callees = callees(links, by_id, implementations, CallTargets.reached(targets))
    serving = SdmapReach.Entries.by_method(links, by_id, implementations)
    pairs = fn type -> for l <- links, l.type == type, do: {l.from, l.to} end

    # Contracts realized by each method: operations it serves or requests,
    # channels it listens on or sends to, triggers that start it. Every
    # realization link leads from the method to the contract. The public
    # API of code is not among them: the public operations show it.
    realized_by = fn types ->
      types
      |> Enum.sort()
      |> Enum.flat_map(pairs)
      |> Enum.filter(fn {m, c} ->
        Map.has_key?(by_id, m) and Map.has_key?(by_id, c) and not api?(by_id[c])
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    end

    %{
      by_id: by_id,
      children: Enum.group_by(elements, & &1.parent),
      representer_of:
        pairs.("represents")
        |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
        |> Map.new(fn {to, froms} -> {to, Enum.min(froms)} end),
      represents:
        "represents"
        |> pairs.()
        |> Enum.filter(fn {_, to} -> Map.has_key?(by_id, to) end)
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)),
      # Only the contracts a method serves, listens on or is started by make
      # it an entry of its bean: one that only uses a table, a service or a
      # value keeps its place among the public operations.
      offered: realized_by.(@entry_links),
      uses: uses,
      elsewhere: elsewhere(links, by_id),
      callees: callees,
      use_reach: callees |> use_reach(uses) |> Map.merge(entered(serving, callees, uses)),
      carries: carried(links, by_id),
      same: same_channels(elements),
      same_operations: same_operations(elements),
      classes: for(e <- elements, e.type == "unit", into: %{}, do: {e.key, e}),
      links: links
    }
  end

  # Where code that several applications contain uses what each of them
  # has for itself (rule 9 of following a chain in the specification):
  # for a method and a contract it uses, the applications that have a
  # contract of their own in its place (`SdmapReach.others/2`). Empty
  # where no applications share code.
  defp elsewhere(links, by_id) do
    if SdmapReach.homes(links, &by_id[&1]) == [], do: %{}, else: others(links, by_id)
  end

  defp others(links, by_id) do
    types = SdmapSpec.Contract.realization_links()

    links
    |> Enum.filter(&(is_map_key(types, &1.type) and is_map_key(by_id, &1.to)))
    |> Enum.group_by(& &1.from, &{&1, by_id[&1.to]})
    |> Enum.flat_map(fn {method, steps} ->
      for {_link, contract} <- steps,
          [_ | _] = others <- [SdmapReach.others(steps, contract)],
          do: {{method, contract.id}, others}
    end)
    |> Map.new()
  end

  # The messages each operation carries, as `data_type` elements of the
  # map: its request, then its response.
  defp carried(links, by_id) do
    rank = %{"request" => 0, "response" => 1}

    for %{type: "carries", attributes: attributes} = l <- links,
        {role, _many} <- SdmapSpec.Carries.roles(attributes),
        Map.has_key?(rank, role),
        match?(%{type: "data_type"}, by_id[l.to]) do
      {l.from, {rank[role], l.to}}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {op, list} -> {op, list |> Enum.uniq() |> Enum.sort()} end)
  end

  # The same channel in several namespaces (such as a topic on a broker
  # per profile) is shown once, as the first of them by id: for each of the
  # others, that one. A channel inside its artifact (see `internal?/2`,
  # such as an event inside the process of an application) is none of
  # these: each application has its own, also where several have an event
  # of one class (rule 9 of following a chain in the specification).
  defp same_channels(elements) do
    artifacts = for %{type: "artifact"} = a <- elements, into: %{}, do: {a.id, a}
    inside? = fn c -> is_map_key(artifacts, c.parent) and internal?(c, artifacts[c.parent]) end

    elements
    |> Enum.filter(&(&1.type == "channel" and not inside?.(&1)))
    |> Enum.group_by(&{event_technology(&1), contract_address(&1)})
    |> Enum.flat_map(fn {_, list} ->
      [first | rest] = Enum.sort_by(list, & &1.id)
      for e <- rest, do: {e.id, first.id}
    end)
    |> Map.new()
  end

  @doc """
  The same operation in several namespaces (such as a gRPC method whose
  target depends on the profile) is one contract of a diagram, as the
  first of them by id, like a channel: for each of the others, the id of
  that one. Only operations with a `short_name` have a name that already
  names the service; which namespace applies where is a matter of a
  runtime view, and the map keeps every one of them. Other operations
  (`GET /health`) may share a name across services, so they stay apart.
  """
  @spec same_operations([SdmapSdk.Element.t()]) :: %{String.t() => String.t()}
  def same_operations(elements) do
    elements
    |> Enum.filter(&(&1.type == "operation" and is_binary(&1.attributes["short_name"])))
    |> Enum.group_by(&{contract_technology(&1), contract_address(&1)})
    |> Enum.flat_map(fn {_, list} ->
      [first | rest] = Enum.sort_by(list, & &1.id)
      for e <- rest, do: {e.id, first.id}
    end)
    |> Map.new()
  end

  # The name of a contract as diagrams show it: the name of the map
  # (`DB_HOST`, `Greeter/Chat`, `OrderPlaced`, `orders`), but a command
  # without the name of its program.
  defp contract_name(%{type: "operation"} = c) do
    if contract_technology(c) == "cli",
      do: command_name(c),
      else: SdmapUml.Requests.contract_name(c)
  end

  defp contract_name(c), do: SdmapSpec.Contract.shown_name(c)

  # A command by its words without the program's name, which the
  # interface's name says: "query entries" for "sdmap query entries".
  defp command_name(c) do
    case get_in(c.attributes, ["cli", "command"]) do
      [_ | _] = words -> Enum.join(words, " ")
      _ -> c.name
    end
  end

  # A contract's name with its technology as a stereotype where the short
  # name leaves it out: «kafka» orders, «file» /exchange/invoices/ *.xml.
  defp contract_label(%{type: type} = c) when type in ["channel", "config_source"],
    do: "«" <> String.replace(event_technology(c), "_", " ") <> "» " <> contract_name(c)

  defp contract_label(%{type: "trigger"} = c) do
    if file?(c), do: "«file» " <> file_member(c).name, else: contract_name(c)
  end

  defp contract_label(c), do: contract_name(c)

  # A representing element (such as a Spring bean) as a node: its name,
  # and, with the full map, the contracts and public operations of the
  # code it represents.
  defp representer(c, full) do
    node = %Node{id: c.id, element: c.id, kind: :class, name: c.name, layers: c.layers}

    case full && Map.get(full.represents, c.id, []) do
      nil ->
        node

      [] ->
        node

      represented ->
        represented = represented |> Enum.map(&full.by_id[&1]) |> Enum.sort_by(&{&1.key, &1.id})
        # A method with a representer of its own (such as a `@Bean`
        # method that a setup box stands for) shows there, not here.
        methods =
          represented
          |> Enum.flat_map(&methods_of(&1, full))
          |> Enum.reject(&(Map.get(full.representer_of, &1.id, c.id) != c.id))

        realizing = Enum.filter(methods, &Map.has_key?(full.offered, &1.id))

        contracts =
          realizing
          |> Enum.flat_map(&full.offered[&1.id])
          |> Enum.map(&Map.get(full.same, &1, &1))
          |> Enum.map(&Map.get(full.same_operations, &1, &1))
          |> Enum.uniq()
          |> Enum.map(&full.by_id[&1])
          |> Enum.sort_by(&{contract_name(&1), &1.id})
          |> Enum.map(&%Member{element: &1.id, name: contract_label(&1)})

        realizing_ids = MapSet.new(realizing, & &1.id)

        public =
          for m <- methods,
              not MapSet.member?(realizing_ids, m.id),
              not accessor?(m),
              op = operation(m, full.by_id[m.parent], package_of(m, full)),
              op.visibility == "+" and "create" not in op.stereotypes,
              do: op

        offering =
          for m <- realizing,
              do: operation(m, full.by_id[m.parent], package_of(m, full))

        behaviours =
          (offering ++ public)
          |> Enum.sort_by(&{&1.name, &1.parameters || [], &1.element})
          |> Enum.map(&%{&1 | uses: uses(&1.element, full)})

        %{
          node
          | contracts: contracts,
            attributes: state_of(represented, methods),
            operations: Enum.sort_by(public, &operation_order/1),
            representer: true,
            behaviours: behaviours
        }
    end
  end

  # The methods each method calls, with the methods a dispatched call
  # reaches in its place (see `SdmapReach.Dispatch.reached/2`), sorted.
  defp callees(links, by_id, implementations, reached) do
    for(
      %{type: "calls", from: f, to: t} = l <- links,
      to <- SdmapReach.Dispatch.followed_in(l, reached[{f, t}], implementations, by_id),
      f != to,
      do: {f, to}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {f, ts} -> {f, ts |> Enum.uniq() |> Enum.sort()} end)
  end

  # The methods with uses that each method that runs for entries alone
  # reaches for them, as `use_reach/2` has them for the other methods.
  defp entered(serving, callees, uses) do
    for {method, graph} <- SdmapReach.Entries.behind(serving, callees), into: %{} do
      {method, for({id, _to} <- graph, is_map_key(uses, id), into: MapSet.new(), do: id)}
    end
  end

  # The contracts a behaviour uses (see `SdmapUml.Use`): those of its own
  # realization links, then those of the methods it reaches by calls,
  # directly or through others, except what starts those; a contract
  # reached through a method of another class is `deep`, one reached
  # through a method of the same class (such as a private helper) is the
  # bean's own use. Of what code that several applications contain uses of
  # each of them, a behaviour of one application reaches its own (see
  # `elsewhere/2`). Each contract once per side, the same channel or gRPC
  # method in several namespaces as one (see `same_channels/1`,
  # `same_operations/1`), the bean's own use first; sorted by side, name
  # and id.
  defp uses(method, full) do
    own = Map.get(full.uses, method, [])
    reached = full.use_reach |> Map.get(method, MapSet.new()) |> MapSet.delete(method)

    class = parent_of(full, method)
    home = full.by_id[method].source

    reached_uses =
      for m <- Enum.sort(MapSet.to_list(reached)),
          {type, contract} = use <- Map.get(full.uses, m, []),
          type not in @entry_links,
          home not in Map.get(full.elsewhere, {m, contract}, []),
          do: {use, parent_of(full, m) != class}

    Enum.map(own, &{&1, false})
    |> Enum.concat(Enum.sort_by(reached_uses, &elem(&1, 1)))
    |> Enum.flat_map(fn {{type, contract}, deep?} ->
      contract = Map.get(full.same, contract, contract)
      contract = full.by_id[Map.get(full.same_operations, contract, contract)]
      use = use_of(type, contract, deep?)

      case type == "exposes" && Map.get(full.carries, contract.id, []) do
        [_ | _] = messages -> Enum.map(messages, &message_use(&1, use, full))
        _ -> [%{use | structure: event_class(contract, full)}]
      end
    end)
    |> Enum.uniq_by(&{&1.side, &1.element, &1.back})
    |> Enum.sort_by(&{&1.side, &1.name, &1.element, &1.back})
  end

  # The key of the class of an event (its data structure), if the map
  # has the class.
  defp event_class(%{type: "channel"} = channel, full) do
    with %{"class" => class} <- channel.attributes[event_technology(channel)],
         %{} <- full.classes[class],
         do: class,
         else: (_ -> nil)
  end

  defp event_class(_contract, _full), do: nil

  # A message that an operation a behaviour serves carries, in place of the
  # operation: its request starts the behaviour, its response goes back.
  defp message_use({rank, id}, %SdmapUml.Use{} = op, full) do
    message = full.by_id[id]

    %{
      op
      | element: id,
        name: message.name,
        shape: "message",
        start: op.start and rank == 0,
        back: rank == 1,
        operation: op.element,
        structure: if(message.type == "data_type", do: message.key)
    }
  end

  defp parent_of(full, id) do
    case full.by_id[id] do
      %{parent: parent} -> parent
      _ -> nil
    end
  end

  # For each method, the methods with uses (in `uses`) that it reaches by
  # one or more calls, as a set; computed once for all methods over the
  # strongly connected components of the calls (Tarjan's algorithm), which
  # come callees first, so each component unites those of its callees.
  @doc false
  # Public for its property test only.
  @spec use_reach(%{String.t() => [String.t()]}, %{String.t() => term()}) ::
          %{String.t() => MapSet.t(String.t())}
  def use_reach(callees, uses) do
    st = %{i: 0, index: %{}, low: %{}, stack: [], on: MapSet.new(), reach: %{}}

    callees
    |> Map.keys()
    |> Enum.sort()
    |> Enum.reduce(st, fn v, st ->
      if Map.has_key?(st.index, v), do: st, else: connect(v, callees, uses, st)
    end)
    |> Map.fetch!(:reach)
  end

  defp connect(v, callees, uses, st) do
    st = %{
      st
      | index: Map.put(st.index, v, st.i),
        low: Map.put(st.low, v, st.i),
        i: st.i + 1,
        stack: [v | st.stack],
        on: MapSet.put(st.on, v)
    }

    st =
      Enum.reduce(Map.get(callees, v, []), st, fn w, st ->
        cond do
          not Map.has_key?(st.index, w) ->
            st = connect(w, callees, uses, st)
            %{st | low: Map.update!(st.low, v, &min(&1, st.low[w]))}

          MapSet.member?(st.on, w) ->
            %{st | low: Map.update!(st.low, v, &min(&1, st.index[w]))}

          true ->
            st
        end
      end)

    if st.low[v] == st.index[v], do: component(v, callees, uses, st), else: st
  end

  # Pops the component of `v` and sets the reach of each of its methods:
  # the methods with uses among its callees outside it and what they reach,
  # and, if it is a cycle, its own methods with uses.
  defp component(v, callees, uses, st) do
    {members, [^v | stack]} = Enum.split_while(st.stack, &(&1 != v))
    members = [v | members]
    in_component = MapSet.new(members)

    own =
      if length(members) > 1,
        do: for(m <- members, Map.has_key?(uses, m), into: MapSet.new(), do: m),
        else: MapSet.new()

    reach =
      for m <- members,
          w <- Map.get(callees, m, []),
          not MapSet.member?(in_component, w),
          reduce: own do
        acc ->
          acc = if Map.has_key?(uses, w), do: MapSet.put(acc, w), else: acc
          MapSet.union(acc, Map.get(st.reach, w, MapSet.new()))
      end

    %{
      st
      | stack: stack,
        on: MapSet.difference(st.on, in_component),
        reach: Enum.reduce(members, st.reach, &Map.put(&2, &1, reach))
    }
  end

  defp use_of(type, contract, deep?) do
    {concept, _role} = Map.fetch!(SdmapSpec.Contract.realization_links(), type)
    technology = get_in(contract.attributes, ["contract", "technology"])
    known_from = SdmapSpec.Contract.known_from(contract)

    %SdmapUml.Use{
      element: contract.id,
      name: if(known_from, do: contract.name, else: contract_name(contract)),
      side: if(type in @entry_links, do: :in, else: :out),
      technology: known_from || if(is_binary(technology), do: technology),
      shape: use_shape(contract, technology),
      category: SdmapSpec.Contract.category(concept),
      start: type in @entry_links,
      deep: deep?
    }
  end

  # A file whose path ends in a slash is a folder.
  defp use_shape(%{type: "dataset"} = c, "file"),
    do: if(String.ends_with?(file_path(c), "/"), do: "folder", else: "file")

  defp use_shape(%{type: "dataset", attributes: a}, technology) do
    if a["shape"] == "table" or is_map_key(a, "graph"),
      do: "table",
      else: use_shape("dataset", technology)
  end

  defp use_shape(%{type: type}, technology), do: use_shape(type, technology)

  defp use_shape("dataset", tech) when tech in ["folder", "directory"], do: "folder"
  defp use_shape("dataset", _tech), do: "records"
  defp use_shape("operation", _tech), do: "call"
  defp use_shape("channel", _tech), do: "channel"
  defp use_shape("trigger", _tech), do: "trigger"
  defp use_shape("config_source", _tech), do: "config"
  defp use_shape(_type, _tech), do: "other"

  defp methods_of(%{type: "unit"} = c, full) do
    for m <- Map.get(full.children, c.id, []),
        m.type == "function",
        "synthetic" not in Map.get(m.attributes, "access", []),
        m.attributes["kind"] != "static_initializer",
        do: m
  end

  defp methods_of(%{type: "function"} = m, _full), do: [m]

  # A component that represents a component (a gRPC service its bean) has
  # the methods of what that one represents.
  defp methods_of(%{type: "component"} = c, full) do
    for id <- Map.get(full.represents, c.id, []),
        e = full.by_id[id],
        e != nil,
        m <- methods_of(e, full),
        do: m
  end

  defp methods_of(_element, _full), do: []

  # The package of an element, or a stand-in for the default package.
  defp package_of(e, full) do
    case e.parent && full.by_id[e.parent] do
      nil -> %{key: "(default package)"}
      %{type: "namespace"} = p -> p
      parent -> package_of(parent, full)
    end
  end

  ## Code

  defp code(base, packages, children) do
    entries = code_entries(packages, children, & &1.key)
    group(base <> "/code", "Code", :package, nest(entries, base <> "/code/", "."), [])
  end

  # The packages with their classes, each under the segments of its path,
  # for `nest/3`; `path` gives the dotted path of a package.
  defp code_entries(packages, children, path) do
    for p <- packages do
      classes = descendants_of_type(p.id, children, "unit")

      package = %Node{
        id: p.id,
        element: p.id,
        kind: :package,
        name: p.name,
        layers: p.layers,
        annotations: annotation_names(p)
      }

      class_nodes =
        classes |> Enum.map(&class(&1, p, children)) |> Enum.sort_by(&{&1.name, &1.id})

      {String.split(path.(p), "."), package, class_nodes}
    end
  end

  ## Nesting by path

  # Nests packages (or folders) by the segments of their path. Each entry
  # is {segments, node or nil, leaves}: the node of that path if the map
  # has an element for it, and what it holds (classes, files). A path with
  # neither a node nor leaves of its own and exactly one path below it is
  # merged with that one, so that `com` → `example` → `utils` becomes one
  # package `com.example.utils`; a node is named by its path below its
  # parent. A path without an element gets the id `prefix` + its full path.
  # Paths come first, then leaves, each in the given order.
  @spec nest([{[String.t()], Node.t() | nil, [Node.t()]}], String.t(), String.t()) :: [Node.t()]
  defp nest(entries, prefix, sep) do
    {here, deeper} = Enum.split_with(entries, fn {segments, _, _} -> segments == [] end)
    nested(deeper, [], prefix, sep) ++ Enum.flat_map(here, fn {_, _, leaves} -> leaves end)
  end

  defp nested(entries, above, prefix, sep) do
    entries
    |> below()
    |> Enum.map(fn {segment, sub} ->
      nest_node(above ++ [segment], [segment], sub, prefix, sep)
    end)
  end

  defp nest_node(path, name, entries, prefix, sep) do
    {here, deeper} = Enum.split_with(entries, fn {segments, _, _} -> segments == [] end)
    own = Enum.find_value(here, fn {_, node, _} -> node end)
    leaves = Enum.flat_map(here, fn {_, _, leaves} -> leaves end)

    case {own, leaves, below(deeper)} do
      {nil, [], [{segment, sub}]} ->
        nest_node(path ++ [segment], name ++ [segment], sub, prefix, sep)

      _ ->
        node = own || %Node{id: prefix <> Enum.join(path, sep), kind: :package, name: ""}

        %{
          node
          | name: Enum.join(name, sep),
            children: nested(deeper, path, prefix, sep) ++ leaves
        }
    end
  end

  # The entries grouped by their first segment, with that segment removed,
  # sorted by segment.
  defp below(entries) do
    entries
    |> Enum.group_by(fn {[first | _], _, _} -> first end, fn {[_ | rest], node, leaves} ->
      {rest, node, leaves}
    end)
    |> Enum.sort_by(&elem(&1, 0))
  end

  # Classes below a package, including nested classes, which become
  # siblings of their outer class.
  defp descendants_of_type(id, children, type) do
    for c <- Map.get(children, id, []), c.type == type do
      [c | descendants_of_type(c.id, children, type)]
    end
    |> List.flatten()
  end

  defp class(c, package, children) do
    a = c.attributes
    kind = a["kind"]

    all_methods =
      for m <- Map.get(children, c.id, []),
          m.type == "function",
          "synthetic" not in Map.get(m.attributes, "access", []),
          m.attributes["kind"] != "static_initializer",
          do: m

    # Plain getters and setters are the state of the class, not its
    # behaviour: they mark their field instead of being operations.
    {accessors, methods} = Enum.split_with(all_methods, &accessor?/1)
    access = accessed_fields(accessors)

    %Node{
      id: c.id,
      element: c.id,
      kind: :class,
      name: class_name(c.key, package),
      layers: c.layers,
      abstract: "abstract" in Map.get(a, "access", []) and kind == "class",
      stereotypes: kind_stereotypes(kind) ++ extension_list(a, "stereotypes"),
      annotations: annotation_names(c),
      attributes:
        for f <- Map.get(a, "fields", []),
            "synthetic" not in Map.get(f, "access", []) do
          %Member{
            name: f["name"],
            visibility: visibility(Map.get(f, "access", [])),
            type: simple_type(f["generic_type"] || f["type"]),
            static: "static" in Map.get(f, "access", []),
            annotations: f |> Map.get("annotations", []) |> Enum.map(&simple_type(&1["type"])),
            properties: Map.get(access, f["name"], [])
          }
        end,
      operations:
        methods |> Enum.map(&operation(&1, c, package)) |> Enum.sort_by(&operation_order/1)
    }
  end

  # A plain getter or setter of a field of its own class (the method
  # attribute `property`).
  defp accessor?(m), do: match?(%{"name" => _, "access" => _}, m.attributes["property"])

  # For each field with accessors: ["get"], ["set"] or ["get", "set"].
  defp accessed_fields(accessors) do
    accessors
    |> Enum.map(&{&1.attributes["property"]["name"], &1.attributes["property"]["access"]})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {field, kinds} ->
      {field,
       Enum.filter([{"read", "get"}, {"write", "set"}], &(elem(&1, 0) in kinds))
       |> Enum.map(&elem(&1, 1))}
    end)
  end

  # The state of represented classes: their fields with public getters or
  # setters, as properties, sorted by name.
  defp state_of(represented, methods) do
    public =
      for m <- methods, accessor?(m), "public" in Map.get(m.attributes, "access", []), do: m

    access = accessed_fields(public)

    types =
      for c <- represented,
          f <- Map.get(c.attributes, "fields", []),
          into: %{},
          do: {f["name"], f["generic_type"] || f["type"]}

    access
    |> Enum.sort()
    |> Enum.map(fn {field, kinds} ->
      %Member{name: field, type: types[field] && simple_type(types[field]), properties: kinds}
    end)
  end

  defp class_name(key, package) do
    prefix = if package.key == "(default package)", do: "", else: package.key <> "."
    key |> String.replace_prefix(prefix, "") |> ClassName.dotted()
  end

  defp kind_stereotypes(kind) when kind in ~w(interface enum record annotation behaviour),
    do: [kind]

  defp kind_stereotypes(_kind), do: []

  # Lists that analyzers put into a map-valued attribute, such as
  # %{"spring" => %{"stereotypes" => [...]}}.
  defp extension_list(attributes, name) do
    attributes
    |> Enum.sort()
    |> Enum.flat_map(fn
      {_key, %{^name => list}} when is_list(list) ->
        Enum.filter(list, &(is_binary(&1) and &1 != ""))

      _ ->
        []
    end)
    |> Enum.uniq()
  end

  defp operation(m, class, package) do
    a = m.attributes
    access = Map.get(a, "access", [])
    constructor? = a["kind"] == "constructor"

    %Member{
      element: m.id,
      name:
        if(constructor?,
          do: class_name(class.key, package) |> String.split(".") |> List.last(),
          else: method_name(m.key)
        ),
      visibility: visibility(access),
      parameters: Enum.map(parameter_types(a), &simple_type/1),
      type:
        if(constructor? or a["returns"] in [nil, "void"],
          do: nil,
          else: simple_type(a["generic_returns"] || a["returns"])
        ),
      static: "static" in access,
      stereotypes:
        if(constructor?, do: ["create"], else: []) ++
          if(a["kind"] == "callback", do: ["callback"], else: []) ++ extension_list(a, "roles"),
      annotations: m |> annotation_names(),
      properties: if(a["optional"] == true, do: ["optional"], else: [])
    }
  end

  # The declared parameter types, with type arguments where known.
  defp parameter_types(a) do
    erased = Map.get(a, "parameters", [])

    case a["generic_parameters"] do
      generic when is_list(generic) and length(generic) == length(erased) -> generic
      _ -> erased
    end
  end

  defp operation_order(op),
    do: {if("create" in op.stereotypes, do: 0, else: 1), op.name, op.parameters}

  defp method_name(key), do: key |> String.split("#") |> Enum.at(1) |> String.split("(") |> hd()

  defp annotation_names(element),
    do: element.attributes |> Map.get("annotations", []) |> Enum.map(&simple_type(&1["type"]))

  defp visibility(access) do
    cond do
      "public" in access -> "+"
      "private" in access -> "-"
      "protected" in access -> "#"
      true -> "~"
    end
  end

  @doc """
  The simple name of a Java type: without package, nested classes joined
  with a dot, array brackets and type arguments kept, each with its simple
  name.

      iex> SdmapUml.Build.simple_type("java.util.Map$Entry[]")
      "Map.Entry[]"

      iex> SdmapUml.Build.simple_type("java.util.Map<java.lang.String, ? extends com.x.Pet[]>")
      "Map<String, ? extends Pet[]>"
  """
  @spec simple_type(String.t() | nil) :: String.t() | nil
  def simple_type(nil), do: nil
  def simple_type(type), do: ClassName.short(type)

  ## Database

  defp database(_base, []), do: nil

  defp database(base, tables) do
    by_file = Enum.group_by(tables, &(own(&1)["schema_file"] || ""))

    table_nodes = fn list ->
      list |> Enum.sort_by(&{&1.name, &1.id}) |> Enum.map(&table_node/1)
    end

    children =
      case Map.keys(by_file) do
        [_one] ->
          table_nodes.(tables)

        files ->
          for file <- Enum.sort(files) do
            %Node{
              id: base <> "/database/" <> file,
              kind: :package,
              name: if(file == "", do: graph_technology(by_file[file]), else: file),
              children: table_nodes.(by_file[file])
            }
          end
      end

    %Node{
      id: base <> "/database",
      kind: :package,
      name: "Database",
      children: children,
      port: :required
    }
  end

  # What stands for the schema file of graph data, which has none.
  defp graph_technology(datasets) do
    if Enum.all?(datasets, &graph/1),
      do: hd(datasets).attributes["contract"]["technology"],
      else: ""
  end

  defp table_node(t) do
    {stereotype, name, attributes} = graph(t) || table(t)
    key = if stereotype == "table", do: "PK", else: "ID"

    %Node{
      id: t.id,
      element: t.id,
      kind: :table,
      name: name,
      stereotypes: [stereotype],
      layers: t.layers,
      attributes:
        for {name, type, key?} <- attributes do
          %Member{name: name, type: type, properties: if(key?, do: [key], else: [])}
        end
    }
  end

  defp table(t) do
    pk = Map.get(own(t), "primary_key", [])

    # `shape` says what the data are, else the type of the element does.
    {t.attributes["shape"] || t.type, t.name,
     for(c <- Map.get(own(t), "columns", []), do: {c["name"], c["type"], c["name"] in pk})}
  end

  @doc """
  What a `dataset` of a graph database shows: its kind (`node` or
  `relationship`), the label or type without the pattern around it, and
  its properties, each with its simple type and whether it identifies;
  `nil` for any other element.
  """
  @spec graph(SdmapSdk.Element.t()) ::
          {String.t(), String.t(), [{String.t(), String.t() | nil, boolean()}]} | nil
  def graph(%{type: "dataset", attributes: %{"graph" => %{"kind" => kind} = graph}} = e) do
    ids = Map.get(graph, "identifier", [])

    {kind, Regex.replace(~r/\A(?:\(:(.*)\)|\[:(.*)\])\z/su, e.name, "\\1\\2"),
     for p <- Map.get(graph, "properties", []) do
       {p["name"], simple_type(p["type"]), p["name"] in ids}
     end}
  end

  def graph(_element), do: nil

  ## Configuration

  defp configuration(_base, []), do: nil

  defp configuration(base, keys) do
    %Node{
      id: base <> "/configuration",
      kind: :class,
      name: "Configuration",
      stereotypes: ["properties"],
      port: :required,
      wide: true,
      layers: layers_of(keys),
      attributes:
        for k <- keys do
          %Member{
            element: k.id,
            name: k.key,
            properties:
              joined("profiles ", Map.get(k.attributes, "profiles", [])) ++
                joined("required in ", Map.get(k.attributes, "required", [])) ++
                if(k.attributes["secret"], do: ["secret"], else: [])
          }
        end
    }
  end

  ## Environment

  # What the artifact requires from its environment: its required
  # interface, drawn as a socket. It lists what the environment provides:
  # environment variables first, then files and system properties, each
  # with its technology as a stereotype. How a value reaches the process
  # (a command line argument, or a system property that only stands for
  # one) is a matter of a runtime view, so the diagram leaves out command
  # line arguments and the system properties they stand for.
  defp environment(_base, []), do: nil

  defp environment(base, sources) do
    shown = provided_by_environment(sources)

    %Node{
      id: base <> "/environment",
      kind: :interface,
      name: "Environment",
      stereotypes: ["interface"],
      port: :required,
      wide: true,
      layers: layers_of(sources),
      attributes:
        for s <- Enum.sort_by(shown, &environment_order/1) do
          file = Map.get(s.attributes, "file", %{})

          %Member{
            element: s.id,
            name: s.name,
            stereotypes: source_stereotypes(s),
            properties:
              if(file["config_tree"], do: ["config tree"], else: []) ++
                if(s.attributes["secret"], do: ["secret"], else: [])
          }
        end
    }
  end

  defp provided_by_environment(sources) do
    arguments =
      for s <- sources, source_technology(s) == "argument", into: MapSet.new() do
        get_in(s.attributes, ["argument", "name"])
      end

    Enum.filter(sources, fn s ->
      case source_technology(s) do
        "argument" ->
          false

        "env" ->
          true

        _ ->
          not MapSet.member?(arguments, own(s)["name"])
      end
    end)
  end

  defp environment_order(s),
    do: {source_technology(s) != "env", source_technology(s), s.name, s.id}

  defp source_technology(s), do: get_in(s.attributes, ["contract", "technology"])

  defp source_stereotypes(s) do
    case {s.attributes["stereotypes"], source_technology(s)} do
      {[_ | _] = stereotypes, _} -> stereotypes
      {_, technology} when technology in ["env", nil] -> []
      {_, technology} -> [technology]
    end
  end

  # One property for a list: "profiles dev, prod".
  defp joined(_prefix, []), do: []
  defp joined(prefix, list), do: [prefix <> Enum.join(list, ", ")]

  ## Events

  # The channels inside the artifact (such as Spring application events,
  # whose namespace is the artifact itself) that nothing publishes or
  # listens to, each as an artifact with its technology as a stereotype
  # and its simple name: «spring event» OrderPlaced. One that is published
  # or listened to shows as an edge between its publishers and listeners
  # and as a contract of their beans instead.
  defp events(base, channels, artifact, directions) do
    nodes =
      for c <- channels, internal?(c, artifact), not Map.has_key?(directions, c.id) do
        %Node{
          id: c.id,
          element: c.id,
          kind: :artifact,
          name: c.name,
          stereotypes: [String.replace(event_technology(c), "_", " ")],
          layers: c.layers
        }
      end

    group(base <> "/events", "Events", :package, Enum.sort_by(nodes, &{&1.name, &1.id}), [])
  end

  # The channels to other systems, as two interfaces of the component: the
  # required "Emitted events" with those the artifact publishes to (and, in a
  # compartment of their own, those it uses neither way), and the provided
  # "Consumed events" with those it listens on. A channel used both ways is
  # in both. The same channel in several namespaces (such as a topic on a
  # broker per profile) is one entry: which namespace applies where is a
  # matter of a runtime view.
  defp events_apis(base, channels, artifact, directions) do
    entries =
      channels
      |> Enum.reject(&internal?(&1, artifact))
      |> Enum.sort_by(&{&1.name, event_technology(&1), contract_address(&1), &1.id})
      |> Enum.chunk_by(&{event_technology(&1), contract_address(&1)})
      |> Enum.map(&event_entry(&1, directions))

    in_section = fn type -> for {_same, m, uses} <- entries, type in uses, do: m end
    unused = for {_same, m, []} <- entries, do: m

    published = [{"publish", in_section.("publishes")}, {"unused", unused}]
    listened = [{"listen", in_section.("listens")}]

    Enum.reject(
      [
        events_api(base <> "/api/events", "Emitted events", :required, published, entries),
        events_api(
          base <> "/api/events/listened",
          "Consumed events",
          :provided,
          listened,
          entries
        )
      ],
      &is_nil/1
    )
  end

  defp events_api(id, name, port, sections, entries) do
    case Enum.reject(sections, &(elem(&1, 1) == [])) do
      [] ->
        nil

      sections ->
        shown = MapSet.new(for {_, members} <- sections, m <- members, do: m.element)
        same = for {[first | _] = same, _m, _uses} <- entries, first.id in shown, c <- same, do: c

        %Node{
          id: id,
          kind: :interface,
          name: name,
          stereotypes: ["interface"],
          port: port,
          layers: layers_of(same),
          sections: sections,
          owns: same |> Enum.map(& &1.id) |> Enum.sort()
        }
    end
  end

  # One entry for the same channel in all its namespaces, and how the map
  # uses it in any of them.
  defp event_entry([first | _] = same, directions) do
    uses = same |> Enum.flat_map(&Map.get(directions, &1.id, [])) |> Enum.uniq()

    member = %Member{
      element: first.id,
      name: first.name,
      stereotypes: [event_technology(first)]
    }

    {same, member, uses}
  end

  defp internal?(channel, artifact),
    do: get_in(channel.attributes, ["contract", "namespace"]) == own_namespace(artifact)

  defp own_namespace(%{attributes: %{"group" => g, "artifact" => a}})
       when is_binary(g) and is_binary(a),
       do: g <> ":" <> a

  defp own_namespace(%{source: source}), do: source

  defp event_technology(c), do: get_in(c.attributes, ["contract", "technology"]) || "channel"

  # The address of a contract, which is the same in every namespace.
  defp contract_address(c), do: get_in(c.attributes, ["contract", "address"]) || c.name

  ## Files

  # The files and folders the artifact uses, as two interfaces of the
  # component: the required "Files" with
  # what it reads or writes, in a compartment per way it uses them, and the
  # provided "File triggers" with the folders whose arriving files start
  # it. This follows the Database and the Emitted events: what the component
  # needs is a socket, what starts it a ball.
  defp files_apis(base, files, triggers, directions) do
    entries =
      for f <- Enum.sort_by(files, &{&1.key, &1.id}),
          do:
            {file_member(f),
             Enum.filter(Map.get(directions, f.id, []), &(&1 in ["reads", "writes"]))}

    section = fn uses -> for {m, ^uses} <- entries, do: m end

    sections =
      Enum.reject(
        [
          {"read", section.(["reads"])},
          {"write", section.(["writes"])},
          {"read/write", section.(["reads", "writes"])},
          {"unused", section.([])}
        ],
        &(elem(&1, 1) == [])
      )

    Enum.reject(
      [
        files_api(base <> "/api/files", "Files", :required, files, sections: sections),
        files_api(base <> "/api/files/triggers", "File triggers", :provided, triggers,
          attributes: Enum.map(Enum.sort_by(triggers, &{&1.key, &1.id}), &file_member/1)
        )
      ],
      &is_nil/1
    )
  end

  defp files_api(_id, _name, _port, [], _members), do: nil

  defp files_api(id, name, port, elements, members) do
    struct!(
      %Node{
        id: id,
        kind: :interface,
        name: name,
        stereotypes: ["interface"],
        port: port,
        wide: true,
        layers: layers_of(elements)
      },
      members
    )
  end

  # A file or folder by its path, with the patterns of the files in a
  # folder: `/exchange/invoices/ *.xml`, `/in/orders/ *.csv, {}.csv`; «folder» or «file» as stereotype.
  defp file_member(e) do
    path = file_path(e)
    patterns = List.wrap(get_in(e.attributes, ["file", "patterns"]))

    %Member{
      element: e.id,
      name:
        Enum.join([path | if(patterns == [], do: [], else: [Enum.join(patterns, ", ")])], " "),
      stereotypes: [if(String.ends_with?(path, "/"), do: "folder", else: "file")]
    }
  end

  defp file_path(e),
    do:
      get_in(e.attributes, ["file", "path"]) || get_in(e.attributes, ["contract", "address"]) ||
        e.name

  ## Jobs

  defp jobs(_base, []), do: nil

  defp jobs(base, jobs) do
    %Node{
      id: base <> "/jobs",
      kind: :class,
      name: "Jobs",
      stereotypes: ["scheduled"],
      row: :entry,
      layers: layers_of(jobs),
      operations:
        for j <- Enum.sort_by(jobs, &{&1.name, &1.id}) do
          %Member{
            element: j.id,
            name: j.name,
            properties: job_properties(j)
          }
        end
    }
  end

  @job_keys ~w(cron zone fixed_delay fixed_rate initial_delay time_unit)

  defp job_properties(job) do
    schedule = Map.get(job.attributes, "schedule", %{})
    for k <- @job_keys, v = schedule[k], v != nil, do: "#{k} = #{v}"
  end

  ## Templates and files, by folder

  # A package of files, nested by their paths (`path_of`, the key unless
  # given) without `prefix`.
  defp folders(id, name, elements, prefix, kind, path_of \\ & &1.key)

  defp folders(_id, _name, [], _prefix, _kind, _path_of), do: nil

  defp folders(id, name, elements, prefix, kind, path_of) do
    entries =
      for e <- Enum.sort_by(elements, &{&1.key, &1.id}) do
        path = e |> path_of.() |> String.replace_prefix(prefix, "") |> String.split("/")
        {Enum.drop(path, -1), nil, [file_node(e, kind)]}
      end

    %Node{id: id, kind: :package, name: name, children: nest(entries, id <> "/", "/")}
  end

  defp file_node(e, kind) do
    %Node{
      id: e.id,
      element: e.id,
      kind: :artifact,
      name: file_name(e, kind),
      stereotypes: [if(kind == :template, do: "template", else: "file")],
      layers: e.layers
    }
  end

  defp file_name(e, :template), do: e.key |> String.split("/") |> List.last()
  defp file_name(e, :file), do: e.key |> String.split("/") |> List.last()

  ## Data types

  # A package per technology (the data type's attribute that describes it,
  # named like its layer) with a class per data type: its kind as
  # stereotype, its fields (or an enum's values) as attributes. The classes
  # are packed (see `SdmapUml.Node`), by the file that defines them, then by
  # name, so that nested types follow the type around them.
  defp data_types(_base, []), do: []

  defp data_types(base, types) do
    types
    |> Enum.group_by(&technology/1)
    |> Enum.sort()
    |> Enum.map(fn {technology, list} ->
      short_names = short_type_names(list)

      nodes =
        for t <- Enum.sort_by(list, &{defined_in(&1, technology), &1.name, &1.key}),
            do: data_type_node(t, technology, short_names)

      group(
        base <> "/data_types/" <> technology,
        shown_in(list) || technology <> " data types",
        :package,
        nodes,
        packed: true
      )
    end)
  end

  defp defined_in(t, technology) do
    case t.attributes[technology] do
      %{"file" => file} when is_binary(file) -> file
      _ -> ""
    end
  end

  defp technology(t) do
    Enum.find(t.layers, &is_map(t.attributes[&1])) || "data"
  end

  # The short name of each type by its full name: the name the diagram
  # shows for it (`Order.Line` for `shop.v1.Order.Line`), unless two types
  # share that name.
  defp short_type_names(types) do
    named = for t <- types, do: {t.key |> String.split(" ", parts: 2) |> List.last(), t.name}
    counts = named |> Enum.uniq() |> Enum.frequencies_by(&elem(&1, 1))
    for {full, name} <- named, counts[name] == 1, into: %{}, do: {full, name}
  end

  defp data_type_node(t, technology, short_names) do
    described = Map.get(t.attributes, technology, %{})
    short = &short_type(&1, short_names)

    fields =
      for f <- List.wrap(described["fields"]), is_map(f) do
        %Member{name: f["name"], type: field_type(f, short), properties: number(f)}
      end

    values =
      for v <- List.wrap(described["values"]), is_map(v) do
        %Member{name: v["name"], properties: number(v)}
      end

    %Node{
      id: t.id,
      element: t.id,
      kind: :class,
      name: t.name,
      stereotypes: if(is_binary(described["kind"]), do: [described["kind"]], else: []),
      attributes: fields ++ values,
      layers: t.layers
    }
  end

  defp field_type(%{"label" => "map", "key_type" => k, "type" => v}, short)
       when is_binary(k) and is_binary(v),
       do: "map<#{short.(k)}, #{short.(v)}>"

  defp field_type(%{"label" => "repeated", "type" => type}, short) when is_binary(type),
    do: "repeated " <> short.(type)

  defp field_type(%{"type" => type}, short) when is_binary(type), do: short.(type)
  defp field_type(_, _short), do: nil

  # A field's type by its short name (`OrderStatus` for
  # `shop.orders.v1.OrderStatus`); a type that is not in the map (such as
  # `google.protobuf.Timestamp`), or whose short name two types share,
  # keeps its full name. Scalars (`string`) have no package.
  defp short_type(type, short_names), do: Map.get(short_names, type, type)

  defp number(%{"number" => n}) when is_integer(n), do: ["= #{n}"]
  defp number(_), do: []

  ## Libraries and other elements

  # A library with namespaces of its own, such as an application of an
  # OTP release, holds its code, nested by the names of its namespaces
  # (their keys start with the library's name), after the data types it
  # ships, such as its JSON schemas, as the artifact holds its own (see
  # `data_types/2`). The libraries that analyzers want `shown_in` a group,
  # such as those that the platform ships, are a group of their own, and
  # so are those that the artifact needs but does not bundle.
  defp libraries(base, libs, children) do
    {needed, libs} = Enum.split_with(libs, &(&1.attributes["bundled"] == false))
    {own, grouped} = Enum.split_with(libs, &(shown_in([&1]) == nil))

    nodes =
      Enum.map(own, &library(&1, children)) ++
        for {name, libs} <- grouped |> Enum.group_by(&shown_in([&1])) |> Enum.sort() do
          group(
            base <> "/libraries/in/" <> name,
            name,
            :package,
            Enum.map(libs, &library(&1, children)),
            []
          )
        end ++
        List.wrap(
          group(
            base <> "/libraries/needed",
            "Not bundled",
            :package,
            Enum.map(needed, &library(&1, children)),
            []
          )
        )

    group(base <> "/libraries", "Libraries", :package, nodes, [])
  end

  defp library(l, children) do
    kids = Map.get(children, l.id, [])
    of = fn type -> kids |> Enum.filter(&(&1.type == type)) |> Enum.sort_by(&{&1.key, &1.id}) end

    code = nest(code_entries(of.("namespace"), children, & &1.name), l.id <> "/code/", ".")

    # What the groups above do not show, such as the screen of a web page
    # that the library ships, is in "Other", as for an artifact.
    other = other(l.id, Enum.reject(kids, &(&1.type in known_types())))

    %Node{
      id: l.id,
      element: l.id,
      kind: :library,
      name: l.name,
      stereotypes: ["library"],
      layers: l.layers,
      children:
        data_types(l.id, of.("data_type")) ++
          code ++ List.wrap(library_resources(l.id, of.("resource_file"))) ++ List.wrap(other)
    }
  end

  # The resource files of a library by their names, their paths in it,
  # below the first folder that all of them share, as below the classpath
  # root for an artifact: `priv/app/index.html` is in the folder `app`.
  defp library_resources(id, files) do
    root = shared_folder(Enum.map(files, & &1.name))
    folders(id <> "/resources", "Resources", files, root, :file, & &1.name)
  end

  # The first folder of all the paths, with its "/", if they share one.
  defp shared_folder(paths) do
    case paths |> Enum.map(&String.split(&1, "/", parts: 2)) |> Enum.uniq_by(&hd/1) do
      [[first, _rest]] ->
        if Enum.all?(paths, &String.starts_with?(&1, first <> "/")), do: first <> "/", else: ""

      _ ->
        ""
    end
  end

  defp other(base, elements) do
    group(
      base <> "/other",
      "Other",
      :package,
      elements |> Enum.sort_by(&{&1.name, &1.id}) |> Enum.map(&plain/1),
      []
    )
  end

  # Contracts that a behaviour of the root shows among its uses (the
  # requested gRPC methods and HTTP endpoints of its beans) are not
  # listed in "Other" a second time; the same gRPC method in several
  # namespaces counts as one (`same_operations/1`).
  defp without_used_others(root, nil), do: root

  defp without_used_others(root, full) do
    canonical = &Map.get(full.same_operations, &1, &1)
    used = root |> used_contracts() |> MapSet.new(canonical)

    children =
      Enum.flat_map(root.children, fn
        %Node{id: id} = other when id == root.id <> "/other" ->
          kept = Enum.reject(other.children, &MapSet.member?(used, canonical.(&1.element)))
          if kept == [], do: [], else: [%{other | children: kept}]

        child ->
          [child]
      end)

    %{root | children: children}
  end

  defp used_contracts(node) do
    own = for b <- node.behaviours, u <- b.uses, do: u.operation || u.element
    own ++ Enum.flat_map(node.children, &used_contracts/1)
  end

  defp layers_of(elements),
    do: elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()

  ## Edges

  # For each element shown in a node or as a member of one: the path of
  # node ids from the root to that node.
  defp owners(roots) do
    Enum.reduce(roots, %{}, &collect_owners(&1, [], &2))
  end

  defp collect_owners(node, path, acc) do
    path = path ++ [node.id]
    acc = if node.element, do: Map.put(acc, node.element, path), else: acc

    acc =
      Enum.reduce(node.attributes ++ node.operations, acc, fn
        %Member{element: nil}, acc -> acc
        %Member{element: id}, acc -> Map.put(acc, id, path)
      end)

    # A channel used both ways is in two interfaces (see `events_apis/4`):
    # its edges end at the first, those of listeners at the second (see
    # `listened/1`).
    acc =
      node
      |> Node.section_members()
      |> Enum.map(& &1.element)
      |> Enum.concat(node.owns)
      |> Enum.reduce(acc, &Map.put_new(&2, &1, path))

    Enum.reduce(node.children, acc, &collect_owners(&1, path, &2))
  end

  # For each channel in an interface "Consumed events" (see
  # `events_apis/4`): the path of node ids to it.
  defp listened(roots) do
    for root <- roots,
        %Node{port: :provided, owns: owns} = node <- root.children,
        String.ends_with?(node.id, "/api/events/listened"),
        id <- owns,
        into: %{},
        do: {id, [root.id, node.id]}
  end

  # {from element, to element, kind, label, heuristic?}
  defp relations(elements, by_id, links) do
    class_ids = for e <- elements, e.type == "unit", into: %{}, do: {e.key, e.id}

    # `overrides` and `implements` links between methods add nothing to a diagram: the
    # generalizations and realizations of their classes already show them;
    # nor does a `depends_on` link that a path of others implies.
    implied = implied_dependencies(links)

    from_links =
      for l <- links,
          l.type not in ["overrides", "implements"],
          not MapSet.member?(implied, {l.from, l.to}) do
        {kind, label} =
          case l.type do
            "exposes" -> {:realization, nil}
            type -> {:dependency, Map.get(@link_labels, type, type)}
          end

        {l.from, l.to, kind, label, Map.get(l.attributes, "heuristic") == true}
      end

    from_classes =
      for e <- elements, e.type == "unit", rel <- class_relations(e, class_ids, by_id), do: rel

    from_links ++ from_classes
  end

  # The `depends_on` links from A to C where A also depends on another
  # element B that depends on C, directly or through others: the
  # transitive reduction leaves only the direct dependencies in the
  # diagram. The map and the panel keep every link.
  defp implied_dependencies(links) do
    graph =
      links
      |> Enum.filter(&(&1.type == "depends_on" and &1.from != &1.to))
      |> Enum.group_by(& &1.from, & &1.to)
      |> Map.new(fn {from, tos} -> {from, Enum.uniq(tos)} end)

    for {from, tos} <- graph,
        to <- tos,
        reachable?(graph, List.delete(tos, to), to, MapSet.new([from])),
        into: MapSet.new(),
        do: {from, to}
  end

  # Whether `target` is reachable from one of `queue`, visiting each
  # element once.
  defp reachable?(_graph, [], _target, _seen), do: false
  defp reachable?(_graph, [target | _], target, _seen), do: true

  defp reachable?(graph, [next | rest], target, seen) do
    if MapSet.member?(seen, next),
      do: reachable?(graph, rest, target, seen),
      else: reachable?(graph, Map.get(graph, next, []) ++ rest, target, MapSet.put(seen, next))
  end

  # An edge for events names the class of each event it carries, if the
  # map has it: the event's data structure.
  defp with_types(%Edge{kind: :event, labels: labels} = e, types),
    do: %{e | types: Map.take(types, labels)}

  defp with_types(e, _types), do: e

  # The class of each event inside an artifact, by the event's name, as
  # its node in the artifact's code: the event's data
  # structure. Of events of the same name, the one of the first class.
  defp event_types(elements, roots) do
    class_ids = for e <- elements, e.type == "unit", into: %{}, do: {e.key, e.id}

    nodes =
      roots |> all_nodes() |> Enum.filter(&(&1.kind == :class)) |> Map.new(&{&1.element, &1})

    for c <- elements,
        c.type == "channel",
        %{"class" => class} <- [c.attributes[event_technology(c)]],
        id = class_ids[class],
        nodes[id] != nil,
        reduce: %{} do
      acc ->
        Map.update(acc, c.name, nodes[id], &Enum.min_by([&1, nodes[id]], fn n -> n.id end))
    end
  end

  defp all_nodes(nodes), do: Enum.flat_map(nodes, &[&1 | all_nodes(&1.children)])

  # An event inside an artifact (see `events/4`) as an edge from each
  # method that publishes it to each that listens on it, labelled with the
  # event's name.
  defp events_between(elements, by_id, links) do
    internal =
      for e <- elements,
          e.type == "channel",
          internal?(e, Map.get(by_id, e.parent, %{attributes: %{}})),
          into: %{},
          do: {e.id, e.name}

    ends = fn type ->
      links
      |> Enum.filter(&(&1.type == type and Map.has_key?(internal, &1.to)))
      |> Enum.group_by(& &1.to, & &1.from)
    end

    {publishers, listeners} = {ends.("publishes"), ends.("listens")}

    for {channel, name} <- Enum.sort(internal),
        from <- Map.get(publishers, channel, []),
        to <- Map.get(listeners, channel, []),
        from != to,
        do: {from, to, :event, name, false}
  end

  defp class_relations(class, class_ids, by_id) do
    a = class.attributes

    supers =
      for s <- List.wrap(a["super"]),
          id = class_ids[s],
          id != nil,
          do: {class.id, id, :generalization, nil, false}

    interfaces =
      for i <- Map.get(a, "interfaces", []), id = class_ids[i], id != nil do
        kind = if a["kind"] == "interface", do: :generalization, else: :realization
        {class.id, id, kind, nil, false}
      end

    nesting =
      case by_id[class.parent] do
        %{type: "unit", id: outer} -> [{class.id, outer, :nesting, nil, false}]
        _ -> []
      end

    supers ++ interfaces ++ nesting
  end

  defp add_edges(root, owners, listened, relations, types) do
    # The messages an interface's operations carry are no use of the
    # interface: they get no port of their own (the behaviours that serve
    # the operations show them).
    ports = for c <- root.children, c.port, into: MapSet.new(), do: c.id

    by_container =
      relations
      |> Enum.flat_map(fn {from, to, kind, label, heuristic} ->
        target = if label == "listens", do: listened[to] || owners[to], else: owners[to]

        with pa when is_list(pa) <- owners[from],
             pb when is_list(pb) <- target,
             {:ok, container, a, b} <- split(pa, pb),
             true <- hd(pa) == root.id,
             false <- label == "carries" and MapSet.member?(ports, a) do
          [{container, {a, b, kind}, label, heuristic}]
        else
          _ -> []
        end
      end)
      |> Enum.group_by(&elem(&1, 0))

    put_edges(root, by_container, types)
  end

  # The innermost common node of two paths and the two nodes below it.
  defp split(pa, pb) do
    common = pa |> Enum.zip(pb) |> Enum.take_while(fn {x, y} -> x == y end) |> length()

    if common > 0 and common < length(pa) and common < length(pb),
      do: {:ok, Enum.at(pa, common - 1), Enum.at(pa, common), Enum.at(pb, common)},
      else: :error
  end

  defp put_edges(node, by_container, types) do
    edges =
      by_container
      |> Map.get(node.id, [])
      |> Enum.group_by(&elem(&1, 1))
      |> Enum.map(fn {{from, to, kind}, group} ->
        %Edge{
          from: from,
          to: to,
          kind: kind,
          labels:
            group
            |> Enum.map(&elem(&1, 2))
            |> Enum.reject(&is_nil/1)
            |> Enum.uniq()
            |> Enum.sort(),
          heuristic: Enum.all?(group, &elem(&1, 3))
        }
      end)
      |> Enum.map(&with_types(&1, types))
      |> Enum.sort_by(&{&1.from, &1.to, &1.kind})

    %{node | edges: edges, children: Enum.map(node.children, &put_edges(&1, by_container, types))}
  end

  ## Users of interface entries

  # For each kind of link in @use_links and contract, the elements that
  # use it that way: the sources of those links, of the full map if there
  # is one (only it has the methods), and for a class also the components
  # that represent it; the same channel in several namespaces counts as
  # the one shown.
  defp entry_users(links, full, elements) do
    {links, same, represented_by} =
      case full do
        nil ->
          {links, Map.merge(same_channels(elements), same_operations(elements)), %{}}

        full ->
          by = for {c, classes} <- full.represents, k <- classes, do: {k, c}
          same = Map.merge(full.same, full.same_operations)
          {full.links, same, Enum.group_by(by, &elem(&1, 0), &elem(&1, 1))}
      end

    links
    |> Enum.filter(&(&1.type in @use_links))
    |> Enum.flat_map(fn l ->
      to = Map.get(same, l.to, l.to)
      for from <- [l.from | Map.get(represented_by, l.from, [])], do: {{l.type, to}, from}
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {key, froms} -> {key, froms |> Enum.uniq() |> Enum.sort()} end)
  end

  # Gives each interface of a component the users of its entries (see
  # `SdmapUml.Node`, `users`).
  defp with_users(%Node{kind: :component} = node, entry_users) do
    children =
      for child <- node.children do
        if child.port, do: interface_users(child, entry_users), else: child
      end

    %{node | children: children}
  end

  defp with_users(node, _entry_users), do: node

  defp interface_users(interface, entry_users) do
    kinds = @use_links -- Map.fetch!(@not_used_by, interface.port)

    users =
      for e <- Node.entry_elements(interface),
          list = Enum.flat_map(kinds, &Map.get(entry_users, {&1, e}, [])),
          list != [],
          into: %{},
          do: {e, list |> Enum.uniq() |> Enum.sort()}

    %{interface | users: users}
  end

  ## Layers

  # A grouping node belongs to the layers of everything below it.
  defp with_layers(node) do
    node |> layered() |> elem(0)
  end

  defp layered(node) do
    {children, below} = node.children |> Enum.map(&layered/1) |> Enum.unzip()
    all = (node.layers ++ List.flatten(below)) |> Enum.uniq() |> Enum.sort()
    layers = if node.element, do: node.layers, else: all
    {%{node | children: children, layers: layers}, all}
  end
end
