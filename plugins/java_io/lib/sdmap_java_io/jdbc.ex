# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo.Jdbc do
  @moduledoc """
  Analyzer `java_jdbc`: the tables that the code of each artifact the `jar`
  analyzer found reads and writes through the JDK's JDBC.

      PreparedStatement p = c.prepareStatement("insert into invoice (id) values (?)");
      p.setLong(1, id);
      p.executeUpdate();   // writes invoice

  A method links with `reads` or `writes` to the tables of the SQL that a
  `Statement` or `PreparedStatement` executes, at the call that executes it.
  A statement that is only prepared does nothing;
  one that another method prepares, a field keeps or a caller passes is followed.
  One that other code gets, and nothing in the map is seen to execute, is only
  possible, where it is prepared.
  What `addBatch(String)` collects runs with `executeBatch`. Where one of
  several statements is executed, each is only possible.

  The SQL is what the code assembles; where a caller passes it or a method
  returns it, it is followed there (`SdmapJavaFlow.Texts`), and the access is
  that of the method that decides it. A setting of Spring (`@Value("${app.table}")`)
  has the values of the configuration files. `SdmapSql.Tables` finds the table of a
  name, in the databases of the applications that the artifact belongs to
  (`SdmapSql.homes/2`). A table that nothing else in the map defines is
  added, with `known_from: "sql"`.

  The warning `unresolved_sql` names each call whose SQL or table is not
  known: the code of the map does not say where the statement is prepared, a
  part known only at run time stands for the table, or a `CallableStatement`
  calls a routine. A name of tables in several schemas gives the warning
  `ambiguous_table`. Nothing is executed.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJavaArchive.{Addresses, ClassFile, Others, Unreadable}
  alias SdmapJavaFlow.{CallPlaces, Reaching, Texts, Undoing}
  alias SdmapJavaIo.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Link}
  alias SdmapSpringConfig.Values
  alias SdmapSql.Tables

  @connection "java.sql.Connection"
  @statements ~w(java.sql.Statement java.sql.PreparedStatement java.sql.CallableStatement)
  @executes ~w(execute executeQuery executeUpdate executeLargeUpdate)
  @batches ~w(executeBatch executeLargeBatch)
  @prepares for name <- ~w(prepareStatement prepareCall), do: {@connection, name}
  @runs for s <- @statements, name <- @executes ++ @batches, do: {s, name}
  # The calls that take SQL, or that are made on a statement that has it.
  @takes for(s <- @statements, do: {s, "addBatch"}) ++ @runs ++ @prepares
  @keys for {class, name} <- @runs ++ @prepares, do: "#{class}##{name}("

  @impl true
  def type, do: "java_jdbc"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides, do: ["dataset:sql", "reads:sql", "writes:sql"]

  @doc "Reads the tables found so far, and the classes that map to them."
  @impl true
  def reads, do: ["artifact", "calls", "dataset:sql", "function", "library", "maps:sql", "unit"]

  @doc "Applies if a method prepares or executes a JDBC statement."
  @impl true
  def applies?(input),
    do: Enum.any?(input.elements, &(&1.type == "function" and statements(&1) != []))

  @impl true
  def validate_options(options) do
    errors =
      for key <- options |> Map.keys() |> Enum.sort(),
          do: {"/" <> key, "is not an option of the java_jdbc analyzer"}

    if errors == [], do: :ok, else: {:error, errors}
  end

  @impl true
  def analyze(input), do: Unreadable.analyze(input, &analyzed/1)

  defp analyzed(input),
    do: Others.with_reader(input.elements, input.read, &analyze(input, &1))

  defp analyze(input, others) do
    by_id = Map.new(input.elements, &{&1.id, &1})

    callers =
      input.links |> Enum.filter(&(&1.type == "calls")) |> Enum.group_by(& &1.to, & &1.from)

    results =
      for app <- Analyzer.applications(input, &(statements(&1) != [])),
          found =
            app
            |> Map.merge(%{by_id: by_id, others: others})
            |> found(callers, Analyzer.values(app, input)),
          {home, ns} <- app.homes,
          do: contribution(found, home, ns, tables(app, ns, input))

    {:ok,
     %Contribution{
       elements: results |> Enum.flat_map(& &1.elements) |> Enum.uniq_by(& &1.id),
       links: results |> Enum.flat_map(& &1.links) |> Enum.uniq_by(&Link.sort_key/1),
       diagnostics: results |> Enum.flat_map(& &1.diagnostics) |> Enum.uniq()
     }}
  end

  # The nodes of a method that prepare or execute a statement, each with its number.
  defp statements(%{attributes: %{"control_flow" => %{"nodes" => nodes}}}) when is_list(nodes) do
    for {%{"kind" => "call", "method" => "java.sql." <> _ = key} = node, i} <-
          Enum.with_index(nodes),
        String.starts_with?(key, @keys),
        do: {node, i}
  end

  defp statements(_method), do: []

  # The tables that names stand for: those of the application, and those of
  # the entities of other artifacts that the code uses.
  defp tables(app, ns, input) do
    own = Map.new(app.elements, &{&1.id, nil})

    [
      input.elements |> Tables.contracts("dataset", ns) |> Tables.by_name(),
      Tables.of_used_entities(input.elements, input.links, own, [])
    ]
  end

  ## The statements

  # What the statements say: `{method, place, fact}`.
  defp found(app, callers, values) do
    texts = Analyzer.texts(app, callers, &Analyzer.configured(app, &1), &gives/1)

    texts =
      case values do
        {:ok, values} -> Texts.settled(texts, &Values.texts(values, &1))
        {:error, _reason} -> texts
      end

    calls =
      for {key, %{class: class, methods: methods}} <- app.using,
          {:ok, bytes} <- [app.others.(class)],
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: @takes)],
          m <- parsed.methods,
          method = methods["#{key}##{m.name}#{m.descriptor}"],
          method != nil,
          nodes = statements(method),
          nodes != [],
          given = given(texts, method, m),
          leaving = Reaching.leaving(method, &on/1),
          {node, i} <- nodes,
          {at, value} <- taken(node, i, given),
          do: {{method, at, value}, does(node["method"], i in leaving)}

    facts(texts, calls)
  end

  defp does(@connection <> _, leaves?), do: {:leaves, leaves?}
  defp does(_execution, _leaves?), do: :executes

  # What the calls of a method that take SQL are given, by their nodes.
  defp given(texts, method, m) do
    places = CallPlaces.read(method)
    nodes = List.to_tuple(method.attributes["control_flow"]["nodes"])

    values =
      for site <- Texts.sites(texts, method, m),
          {_line, i} when i != nil <- [CallPlaces.place(places, site)],
          into: %{},
          do: {i, given(method, site)}

    batches =
      for {i, value} <- values,
          %{"method" => key, "on" => %{"node" => on}} <- [elem(nodes, i)],
          key =~ "#addBatch(",
          do: {on, {i, value}}

    %{values: values, batches: Enum.group_by(batches, &elem(&1, 0), &elem(&1, 1))}
  end

  # The SQL of a call, or the statement that has it, `nil` if the code does not
  # tell which.
  defp given(method, %{call: {@connection, _, _} = call, arguments: [sql | _]} = site),
    do: {:statement, [{:text, Texts.mark(call, method.key, site.occurrence)} | sql || [:unknown]]}

  defp given(_method, %{arguments: [sql | _]}), do: {:sql, sql}
  defp given(_method, %{receiver: statement}) when statement in [nil, [:unknown]], do: nil
  defp given(_method, %{receiver: statement}), do: {:statement, statement}

  # The place of a call, once with each SQL that it surely takes.
  defp taken(%{"method" => key} = node, i, given) do
    at = {node["line"], i}
    batch = if key =~ "Batch(", do: given.batches[node["on"]["node"]]
    for {_, value} <- Enum.sort(batch || [{i, given.values[i]}]), do: {at, value}
  end

  # A prepared statement stands for its SQL, for `SdmapJavaFlow.Texts`.
  defp gives({class, name, _}), do: if({class, name} in @prepares, do: :first)

  # The JDK keeps no statement that it is called on.
  defp on(key), do: if(String.starts_with?(key, "java.sql."), do: :done)

  # A statement that other code gets, and that no call here executes, may run there.
  # Of a method reference (`connection::prepareStatement`) the SQL is not known.
  defp facts(texts, calls) do
    {open, calls} = Enum.split_with(calls, &match?({{_, _, nil}, _}, &1))
    why = %{:executes => :prepared, {:leaves, true} => :open}
    prepared = for {call, {:leaves, leaves?}} <- calls, do: {call, leaves?}
    executed = for {call, :executes} <- calls, do: call
    trace = fn {method, _at, {_kind, value}} -> Texts.trace(texts, method, value) end
    taken = for {_, _, {:statement, _}} = call <- executed, do: call
    elsewhere = Texts.unexecuted(prepared, taken, trace)

    placed(texts, executed) ++
      for(
        {{method, at, nil}, does} when is_map_key(why, does) <- open,
        do: {method, at, why[does]}
      ) ++
      for {method, at, fact} <- placed(texts, elsewhere),
          do: {method, {elem(at, 0), elem(at, 1), :unsure}, fact}
  end

  defp placed(texts, calls) do
    calls = for {method, at, {kind, value}} <- calls, do: {kind, {method, at, value}}
    for {_kind, method, at, fact} <- Texts.placed(texts, calls, &said/2), do: {method, at, fact}
  end

  defp said(kind, text) do
    case Texts.made(text) do
      {%{call: {_, "prepareCall", _}}, _call} -> [:routine]
      {_statement, sql} -> accesses(sql)
      nil -> if kind == :sql, do: accesses(text), else: [:prepared]
    end
  end

  defp accesses(text) do
    uses = text |> Addresses.render(fn _ -> nil end) |> SdmapSql.uses()

    accesses =
      for {type, paths} <- [{"reads", uses.reads}, {"writes", uses.writes}],
          path <- paths,
          do: {type, Enum.map(path, &String.downcase/1)}

    if uses.open, do: [:open | accesses], else: accesses
  end

  ## The contribution

  defp contribution(found, home, ns, names) do
    accesses =
      for {method, at, {type, path}} <- found, do: {method, at, type, Tables.named(names, path)}

    partial = for {_, _, _, {:partial, name}} <- accesses, uniq: true, do: name
    matching = Tables.matching(names, partial)

    new =
      for address <- Enum.sort(for {_, _, _, {:new, a}} <- accesses, uniq: true, do: a),
          into: %{},
          do: {address, Tables.unknown(home, ns, address)}

    links =
      for {method, at, type, table} <- accesses, {id, at} <- ids(table, at, new, matching) do
        {{type, method.id, id}, {method, at}}
      end
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort()
      |> Enum.map(fn {{type, from, to}, [{method, _at} | _] = found} ->
        places = Enum.map(found, &elem(&1, 1))
        undone(Link.new(type, from, to, Texts.put_places(%{}, places, method)), method)
      end)

    ambiguous =
      for {method, _, _, {:several, address}} <- accesses,
          uniq: true,
          do: Tables.ambiguous(method, address)

    open =
      for({method, at, why} <- found, is_atom(why), do: {method, elem(at, 0), why}) ++
        for {method, at, _, {:partial, _} = why} <- accesses, do: {method, elem(at, 0), why}

    %{elements: Map.values(new), links: links, diagnostics: Tables.unresolved(open) ++ ambiguous}
  end

  # A write with whether the code rolls it back.
  defp undone(%{type: "writes"} = link, %{attributes: %{"control_flow" => flow}}) do
    steps = Undoing.steps(flow)
    places = if steps == %{}, do: %{}, else: Undoing.places(flow, steps)
    Undoing.put(link, Undoing.persists(places, link.attributes["nodes"]))
  end

  defp undone(link, _method), do: link

  defp ids({:new, address}, at, new, _matching), do: [{new[address].id, at}]
  defp ids({:several, _address}, _at, _new, _matching), do: []

  # Any of the tables that match a part of the name.
  defp ids({:partial, name}, at, _new, matching),
    do: for(id <- matching[name], do: {id, {elem(at, 0), elem(at, 1), :possible}})

  defp ids(id, at, _new, _matching), do: [{id, at}]
end
