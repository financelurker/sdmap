# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Keyed do
  @moduledoc """
  Under which key a field keeps what `SdmapJar.Kept` finds there, so that a key that is
  known picks one of it:

      Map<String, Runnable> jobs = Map.of("a", this::a, "b", this::b);
      jobs.get("b").run();                                  // runs b alone

  A key is a constant: a text, a number, a constant of an enum or a class. An entry has one

    * where the code puts it into a map: `put("a", …)`, `Map.of("a", …)`,
      `Map.entry("a", …)`, or `register("a", …)` with a method of the source that puts its
      parameters there;
    * in a field of an enum, by the constant whose constructor got it: `RED(this::stop)`;
    * in a map of beans that Spring injects, by the names of these;
    * in a map that has its objects by what they say of themselves:
      `put(handler.type(), handler)` and `Collectors.toMap(Handler::type, h -> h)`, where
      `type()` of each class gives one constant.

  A field with an entry whose key is not known, or with two of one key, is left as it is.
  """

  alias SdmapJavaArchive.Hierarchy
  alias SdmapSdk.Element

  @typedoc """
  A key with what is there; a key `nil` is not known, and `{:by, type, signature}` stands for
  what the method gives of each object of the type.
  """
  @type entry :: {map() | nil, term()} | {{:by, String.t(), String.t()}, nil}

  @typedoc "What tells the key of a call, and what is there by key."
  @type picks :: {{:constant, map()} | {:tests, map()}, %{map() => term()}}

  @map ~r/^java\.util\.(concurrent\.)?[A-Za-z]*Map#/
  @puts ~r/#(put|putIfAbsent)\(/
  @same ~r/^java\.util\.(Map#copyOf|Collections#(unmodifiable|synchronized)\w*Map)\(/

  # ---- What the code puts where ----

  @doc """
  What a method tells of keys: `{:keyed, field, entry}`, `{:paired, {method, n}, {field, k}}`
  where the method puts its parameter `n` there under its parameter `k` (or `:object`, where
  a constructor puts it into a field), `{:mapped, field, {key, value}}` for the functions that
  `Collectors.toMap` gets, and `{:with, {method, n}, {object, arguments}, entry}`
  for what a call passes besides an entry, and the static field that gets the object made.
  `made` gives what a value is, and `field` the field that it is.
  """
  @spec facts([map()], [map()], String.t(), (map() -> [term()]), (map() -> term())) :: [tuple()]
  def facts(nodes, static, own, made, field) do
    at = List.to_tuple(nodes)
    objects = for %{"value" => %{"node" => i}} = w <- static, into: %{}, do: {i, static(w)}

    Enum.flat_map(static, &written(&1, at, own, made)) ++
      (nodes
       |> Enum.with_index()
       |> Enum.flat_map(fn {node, i} ->
         written(node, at, own, made) ++
           put(node, at, own, made, field) ++ with_entry(node, objects[i], made)
       end))
  end

  defp static(%{"class" => class, "field" => name}), do: %{"static" => "#{class}##{name}"}

  defp written(%{"kind" => "write", "value" => %{"parameter" => n}} = w, _at, own, _made) do
    if own =~ "#<init>(" and w["of"] == %{"this" => true},
      do: [{:paired, {own, n}, {{w["class"], w["field"]}, :object}}],
      else: []
  end

  defp written(%{"kind" => "write", "class" => class, "field" => name} = w, at, _own, made) do
    case mapped(w["value"], at) do
      nil ->
        for {key, value} <- pairs(w["value"], at, 4),
            entry <- entries(key, value, made),
            do: {:keyed, {class, name}, entry}

      functions ->
        [{:mapped, {class, name}, functions}]
    end
  end

  defp written(_node, _at, _own, _made), do: []

  # `all.stream().collect(Collectors.toMap(Handler::type, h -> h))`.
  defp mapped(%{"node" => i}, at) when i < tuple_size(at) do
    with %{"method" => "java.util.stream.Stream#collect(" <> _, "from" => [%{"node" => i}]} <-
           elem(at, i),
         %{"method" => "java.util.stream.Collectors#toMap(" <> _, "from" => [key, value | _]} <-
           elem(at, i),
         {_, _} = functions <- {function(key, at), function(value, at)},
         do: functions,
         else: (_ -> nil)
  end

  defp mapped(_value, _at), do: nil

  defp function(%{"node" => i}, at), do: elem(at, i)["method"]
  defp function(_value, _at), do: nil

  defp put(%{"method" => method, "from" => [key, value], "on" => on}, at, own, made, field) do
    with true <- method =~ @map and method =~ @puts,
         {_, _} = field <- field.(on) do
      putting(field, {key, value, by(key, value, at)}, own, made)
    else
      _ -> []
    end
  end

  defp put(_node, _at, _own, _made, _field), do: []

  defp putting(field, {_, _, {:by, _, _} = by}, _own, _made), do: [{:keyed, field, {by, nil}}]

  defp putting(field, {%{"parameter" => k}, %{"parameter" => n}, _}, own, _made),
    do: [{:paired, {own, n}, {field, k}}]

  defp putting(field, {key, %{"parameter" => n}, _}, own, _made),
    do: [{:paired, {own, n}, {field, key(key)}}]

  defp putting(field, {key, value, _}, _own, made),
    do: for(entry <- entries(key, value, made), do: {:keyed, field, entry})

  defp with_entry(%{"method" => method, "from" => [_ | _] = from} = node, object, made)
       when is_binary(method) and not is_map_key(node, "lambda") do
    if String.starts_with?(method, "java.") or (object == nil and not match?([_, _ | _], from)),
      do: [],
      else:
        for(
          {value, n} <- Enum.with_index(from),
          entry <- made.(value),
          do: {:with, {method, n}, {object, from}, entry}
        )
  end

  defp with_entry(_node, _object, _made), do: []

  defp entries(key, value, made), do: for(entry <- made.(value), do: {key(key), entry})

  # The keys and values of a map that the code makes at once.
  defp pairs(%{"node" => i}, at, depth) when depth > 0 and i < tuple_size(at),
    do: made_of(elem(at, i), at, depth - 1)

  defp pairs(_value, _at, _depth), do: []

  defp made_of(%{"method" => "java.util.Map#of(" <> _, "from" => from}, _at, _depth),
    do: for([key, value] <- Enum.chunk_every(from, 2, 2, :discard), do: {key, value})

  defp made_of(%{"method" => "java.util.Map#ofEntries(" <> _, "from" => from}, at, _depth) do
    # What is not known of the arguments is nil.
    for %{} = all <- from,
        value <- Map.get(all, "computed", [all]),
        %{"node" => i} <- [value],
        %{"method" => "java.util.Map#entry(" <> _, "from" => [key, value]} <- [elem(at, i)],
        do: {key, value}
  end

  defp made_of(%{"method" => method, "from" => [%{} = from]}, at, depth) do
    if method =~ @same or (method =~ @map and method =~ "#<init>("),
      do: pairs(from, at, depth),
      else: []
  end

  defp made_of(_node, _at, _depth), do: []

  # `put(handler.type(), handler)`.
  defp by(%{"node" => i}, value, at) do
    case elem(at, i) do
      %{"kind" => "call", "method" => method, "on" => ^value} = node
      when not is_map_key(node, "lambda") ->
        [type, signature] = String.split(method, "#", parts: 2)
        if signature =~ "()", do: {:by, type, signature}

      _ ->
        nil
    end
  end

  defp by(_key, _value, _at), do: nil

  defp key(%{"constant" => text} = value),
    do: if(not String.ends_with?(text, ["…", "…\""]) or is_map_key(value, "class"), do: value)

  defp key(%{"static" => _} = value), do: value
  defp key(_value), do: nil

  @doc """
  The entries by field that the facts of `facts/5` and `returned/2` tell, grouped by their
  kinds, with those of calls that pass a key and what belongs to it.
  """
  @spec joined(%{atom() => [tuple()]}) :: [{term(), entry()}]
  def joined(facts) do
    [keyed, paired, gives, given, mapped] =
      for kind <- [:keyed, :paired, :gives, :with, :mapped], do: Map.get(facts, kind, [])

    paired = Enum.group_by(paired, &elem(&1, 0), &elem(&1, 1))
    gives = Map.new(gives)

    passed =
      for {at, {object, from}, entry} <- given,
          {field, how} <- Map.get(paired, at, []),
          how != :object or object != nil,
          do: {field, {told(how, object, from), entry}}

    mapped =
      for {field, {key, value}} <- mapped,
          do: {field, {if(itself?(value, gives), do: asked_of(key, gives)), nil}}

    keyed ++ passed ++ mapped
  end

  defp itself?("java.util.function.Function#identity(" <> _, _gives), do: true
  defp itself?(function, gives), do: gives[function] == :itself

  defp asked_of(function, gives) do
    case gives[function] do
      nil ->
        with [type, signature] <- String.split(function || "", "#", parts: 2),
             true <- signature =~ "()",
             do: {:by, type, signature},
             else: (_ -> nil)

      {:by, _, _} = by ->
        by

      _ ->
        nil
    end
  end

  defp told(:object, object, _from), do: object
  defp told(k, _object, from) when is_integer(k), do: from |> Enum.at(k) |> key()
  defp told(key, _object, _from), do: key

  # ---- Code that a constructor only keeps ----

  @doc """
  The functions that a constructor or an initializer only puts into a field of `picks`, each
  with its key: it runs none of them, but the methods that pick one do. Not if a method
  hands the field on or returns it, or if none uses it.
  """
  @spec only_kept([Element.t()], %{term() => %{map() => term()}}) ::
          MapSet.t({String.t(), term()})
  def only_kept(methods, picks) do
    functions =
      for {at, entries} <- picks,
          {_key, {:lambda, _signature, {c, n, descriptor}}} <- entries,
          do: {at, "#{c}##{n}#{descriptor}"}

    flows =
      for %{attributes: %{"control_flow" => %{"nodes" => nodes}}} = m <- methods,
          do: {m.key, nodes}

    made = made(flows, MapSet.new(functions, fn {{class, _name}, to} -> {class, to} end))
    there = MapSet.new(made, &elem(&1, 0))
    functions = for {{class, _name}, to} = one <- functions, {class, to} in there, do: one
    kept = if functions == [], do: MapSet.new(), else: used(flows, functions)
    for {at, by} <- made, at in kept, into: MapSet.new(), do: by
  end

  # The functions that constructors and initializers keep, with the class and the key of these.
  defp made(flows, functions) do
    for {key, nodes} <- flows,
        [class, "<" <> _] <- [String.split(key, "#", parts: 2)],
        %{"kept" => true, "method" => function} <- nodes,
        {class, function} in functions,
        do: {{class, function}, {key, function}}
  end

  # Those of `functions` whose field methods call on, and nothing hands on or returns.
  defp used(flows, functions) do
    asked = MapSet.new(functions, fn {{_class, name}, _function} -> name end)

    places =
      for {_key, nodes} <- flows,
          at = List.to_tuple(nodes),
          node <- nodes,
          {value, how} <- uses(node),
          name <- names(value, at),
          name in asked,
          into: MapSet.new(),
          do: {name, how}

    for {{class, name}, function} <- functions,
        {name, :on} in places and {name, :given} not in places,
        into: MapSet.new(),
        do: {class, function}
  end

  defp uses(node) do
    given = List.wrap(node["from"]) ++ List.wrap(node["value"])

    for(value <- given, do: {value, :given}) ++
      for(value <- List.wrap(node["on"]), do: {value, :on})
  end

  defp names(%{"field" => name}, _at), do: [name]
  defp names(%{"static" => field}, _at), do: field |> String.split("#") |> tl()

  defp names(%{"node" => i}, at) when i < tuple_size(at) do
    case elem(at, i) do
      %{"kind" => "read", "field" => name} -> [name]
      _ -> []
    end
  end

  defp names(%{"one_of" => values}, at), do: Enum.flat_map(values, &names(&1, at))
  defp names(%{"computed" => values}, at), do: Enum.flat_map(values, &names(&1, at))
  defp names(_value, _at), do: []

  # ---- What a key picks ----

  @doc """
  What a method always returns, as a fact: a constant if it has no parameters, and for the
  body of a lambda its parameter (`{:gives, own, :itself}`) or what a method of this gives.
  """
  @spec returned(String.t(), [map()]) :: [tuple()]
  def returned(own, nodes) do
    lambda? = own =~ "#lambda$"

    case for(%{"kind" => "return"} = n <- nodes, uniq: true, do: n["value"]) do
      [%{"parameter" => 0}] when lambda? ->
        [{:gives, own, :itself}]

      [%{"node" => _} = value] when lambda? ->
        for {:by, _, _} = by <- [by(value, %{"parameter" => 0}, List.to_tuple(nodes))],
            do: {:gives, own, by}

      [value] ->
        if own =~ "()" and key(value) != nil, do: [{:constant, own, value}], else: []

      _ ->
        []
    end
  end

  @doc """
  Where the value `on` in the code of `nodes` is looked up: the field, and what tells the key.
  """
  @spec lookup(map() | nil, tuple()) :: {map(), {:constant, map()} | {:tests, map()}} | nil
  def lookup(%{"node" => i}, nodes) when i < tuple_size(nodes) do
    with %{"kind" => "call", "method" => method, "on" => %{} = on, "from" => [key]} <-
           elem(nodes, i),
         true <- method =~ @map and method =~ "#get(",
         {_, _} = told <- asked(key, nodes),
         do: {on, told},
         else: (_ -> nil)
  end

  def lookup(%{"field" => _, "of" => of} = field, nodes) do
    with {_, _} = told <- asked(of, nodes), do: {field, told}
  end

  def lookup(_on, _nodes), do: nil

  defp asked(%{"node" => i}, nodes) when i < tuple_size(nodes) do
    case elem(nodes, i) do
      %{"method" => "java.lang.Object#getClass(" <> _, "on" => object} -> class_of(object, nodes)
      %{"kind" => "read", "field" => _, "of" => %{"this" => true}} -> {:tests, %{"node" => i}}
      _ -> nil
    end
  end

  defp asked(value, _nodes) do
    cond do
      key(value) != nil -> {:constant, value}
      match?(%{"parameter" => _}, value) -> {:tests, value}
      value == %{"this" => true} or match?(%{"of" => %{"this" => true}}, value) -> {:tests, value}
      true -> nil
    end
  end

  defp class_of(%{"node" => i}, nodes) when i < tuple_size(nodes) do
    case elem(nodes, i) do
      %{"kind" => "create", "class" => class} ->
        {:constant, %{"class" => class, "constant" => "…"}}

      _ ->
        nil
    end
  end

  defp class_of(%{"parameter" => _} = value, _nodes), do: {:tests, %{"class_of" => value}}
  defp class_of(_value, _nodes), do: nil

  @doc """
  What is there by key in each field where all keys are known. `fields` has what these keep,
  and `constants` what methods without parameters give.
  """
  @spec known(
          %{term() => [entry()]},
          %{term() => [term()]},
          %{String.t() => map()},
          Hierarchy.t()
        ) ::
          %{term() => %{map() => term()}}
  def known(keyed, fields, constants, hierarchy) do
    types = for {_field, all} <- keyed, {{:by, type, _}, nil} <- all, into: MapSet.new(), do: type
    objects = Hierarchy.objects(hierarchy, types)

    for {field, all} <- keyed,
        entries = known_in(all, Map.get(fields, field, []), {objects, constants, hierarchy}),
        into: %{},
        do: {field, entries}
  end

  defp known_in([{{:by, type, signature}, nil}], all, {objects, constants, hierarchy}) do
    found =
      for class <- Map.get(objects, type, []),
          do: {given(hierarchy, class, signature, constants), {:object, class, :element}}

    if not Hierarchy.more_below?(hierarchy, type) and
         Enum.all?(all, &(container?(&1) or match?({:object, _, :element}, &1))),
       do: unique(found)
  end

  defp known_in(keyed, all, _context) do
    there = MapSet.new(keyed, &elem(&1, 1))
    if Enum.all?(all, &(&1 in there or container?(&1))), do: unique(keyed)
  end

  # `new HashMap<>()`, which the field keeps itself.
  defp container?({:object, class, :itself}), do: class <> "#" =~ @map
  defp container?(_entry), do: false

  defp given(hierarchy, class, signature, constants) do
    [name, rest] = String.split(signature, "(", parts: 2)

    case Hierarchy.resolve(hierarchy, {class, name, "(" <> rest}) do
      {:ok, {owner, name, descriptor}} -> constants["#{owner}##{name}#{descriptor}"]
      _ -> nil
    end
  end

  defp unique([]), do: nil

  defp unique(keyed) do
    keys = Enum.map(keyed, &elem(&1, 0))
    known? = Enum.all?(keys, &(is_map(&1) and key(&1) != nil))
    if known? and keys == Enum.uniq(keys), do: Map.new(keyed)
  end
end
