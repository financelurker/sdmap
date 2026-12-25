# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.Texts do
  @moduledoc """
  Finds the texts, such as a URL, a statement or a path, that Java code
  passes to a call, also where other methods decide them. It knows plain
  Java only: which call counts and what its text means is up to the
  analyzer that asks.

  `sites/3` gives the values at the calls of a method as it assembles them
  (`SdmapJavaArchive.TextFlow`), and `trace/3` follows the parts of such a
  value through the map:

    * one of several values (`eu ? a : b`) gives each of them;
    * a parameter has what each caller passes, also where the call names a
      method further up that the method overrides or implements, what a
      lambda captures, and each element of what `forEach` or `ifPresent`
      hands to a lambda or method reference;
    * the result of a method of the map is what it returns, with the
      arguments of the call in place of its parameters; of one without
      code, what the methods that implement it return;
    * a field that the configuration does not set (`known?`) has what the
      methods of its class and its super classes store there, as far as the
      code says what that is; else the field stays as it is;
    * an element of a collection is each of those that the code builds it
      from or adds to it, also in a field.

  Callers, results and fields are followed five levels in all. The numbers
  of callers above the direct ones, multiplied, must stay within 2500. Of
  a text with many alternatives, each is in one of the results, but not
  every combination. Nothing is executed.
  """

  alias SdmapJavaArchive.{Addresses, ClassFile, TextFlow}
  alias SdmapJavaFlow.Classes
  alias SdmapSdk.Element

  @max_levels 5
  @max_wide 2_500
  @max_combined 64

  @typedoc """
  What `trace/3` reads: the classes and their methods, the elements by id,
  the ids of the methods that call each method, a reader of class files,
  and whether the configuration says what a field holds.
  """
  @type context :: %{
          java: Classes.t(),
          by_id: %{String.t() => Element.t()},
          callers: %{String.t() => [String.t()]},
          read: (Element.t() -> {:ok, binary()} | term()),
          known?: (Addresses.member() -> boolean()),
          cache: reference()
        }

  @doc """
  The context of `trace/3`. The code of a class is read once per context
  and process.
  """
  @spec context(
          Classes.t(),
          %{String.t() => Element.t()},
          %{String.t() => [String.t()]},
          (Element.t() -> {:ok, binary()} | term()),
          (Addresses.member() -> boolean())
        ) :: context()
  def context(java, by_id, callers, read, known? \\ fn _ -> false end) do
    %{
      java: java,
      by_id: by_id,
      callers: callers,
      read: read,
      known?: known?,
      cache: make_ref()
    }
  end

  @doc """
  The call sites that `method`, parsed as `m`, has in its `addresses`
  (`t:SdmapJavaArchive.Addresses.site/0`), with the values of their
  arguments and receivers as `trace/3` follows them.

  A method reference that is handed the elements of a collection is a call
  with each of them, with `lambda: true`:

      List.of("delete from a", "delete from b").forEach(jdbc::execute);
  """
  @spec sites(context(), Element.t(), map()) :: [map()]
  def sites(ctx, method, %{addresses: sites} = m),
    do: called(ctx, method, sites) ++ referred(ctx, method, Map.get(m, :address_references, []))

  defp called(_ctx, _method, []), do: []

  defp called(ctx, method, sites) do
    calls =
      with %{calls: calls} <- flow(ctx, method),
           do: Map.new(calls, &{{&1.call, &1.occurrence}, &1})

    for site <- sites do
      case calls && calls[{site.call, site.occurrence}] do
        nil ->
          site

        call ->
          arguments = Enum.zip_with(site.arguments, call.arguments, &(&1 && &2))
          %{site | arguments: arguments, receiver: site.receiver && call.receiver}
      end
    end
  end

  # A reference is in the flow where the code makes it, without the
  # argument, and again, with it, where a call hands it out.
  defp referred(ctx, method, references) do
    for {class, name, descriptor} = call <- references,
        %{lambdas: lambdas} <- [flow(ctx, method)],
        arity = length(Addresses.types(descriptor)),
        made = Enum.filter(lambdas, &(&1.call == call)),
        {%{arguments: arguments}, i} <- Enum.with_index(made),
        length(arguments) == arity and arity > 0,
        nones = Enum.map(arguments, fn _ -> nil end) do
      before = made |> Enum.take(i) |> Enum.count(&(length(&1.arguments) < arity))

      %{
        call: {class, name, descriptor},
        lambda: true,
        occurrence: max(before - 1, 0),
        arguments: arguments,
        receiver: nil,
        details: nones,
        elements: nones
      }
    end
  end

  @doc """
  The texts that `value` of `method` stands for, sorted, without repeats:
  one for each way through the code. What is not found is `:unknown`.
  """
  @spec trace(context(), Element.t(), TextFlow.value()) :: [Addresses.value()]
  def trace(ctx, method, value) do
    at = %{method: method, arguments: nil, levels: @max_levels, room: nil, seen: [method.id]}

    texts(ctx, value, at)
  end

  defp texts(ctx, value, at),
    do: ctx |> expand(value, at) |> Enum.map(&plain/1) |> Enum.uniq() |> Enum.sort()

  @doc """
  What the texts of `value` say, each with the method that decides it and
  the line there: `read` gives what an analyzer makes of a text, such as
  the table of a statement, and `line` is that of the call that takes the
  value.

      List<String> read(String file) { return Files.readAllLines(Path.of(file)); }
      List<String> orders() { return read("orders.csv"); }

  `orders` decides the file here, so it belongs to its call of `read`.
  What a method says whatever its callers pass stays with it, and so does
  what no caller decides. A lambda stands for the code that it is part of.
  """
  @spec placed(
          context(),
          Element.t(),
          pos_integer() | nil,
          TextFlow.value(),
          ([Addresses.part()] -> [fact])
        ) :: [{Element.t(), pos_integer() | nil, fact}]
        when fact: term()
  def placed(ctx, method, line, value, read) do
    at = %{method: method, arguments: nil, levels: @max_levels, room: nil, seen: [method.id]}
    found = places(ctx, value, at, {method, line}, [])
    texts = for {text, places} <- found, t <- [text | Enum.flat_map(places, &elem(&1, 1))], do: t
    facts = texts |> Enum.uniq() |> Map.new(&{&1, read.(&1)})

    for {text, [{own, _} | _] = places} <- found, fact <- facts[text], uniq: true do
      # The places from the call up; the first whose own texts say it.
      {{place, line}, _} =
        Enum.find(places, {own, []}, fn {_, texts} -> Enum.any?(texts, &(fact in facts[&1])) end)

      {place, line, fact}
    end
    |> Enum.sort_by(fn {place, line, fact} -> {place.id, line || 0, fact} end)
  end

  # Each text with the places that it came through, from the call up, each
  # with the texts that it gives without its callers. The last one gives
  # the text.
  defp places(ctx, value, at, place, below) do
    for value <- alternatives(value), found <- place(ctx, value, at, place, below), do: found
  end

  defp place(ctx, value, at, place, below) do
    # What it says here is followed as far as from the call itself.
    here = %{at | levels: @max_levels, room: nil, seen: [at.method.id]}
    own = texts(ctx, value, %{here | arguments: fn _ -> nil end})
    path = [{place, own} | below]
    calls = if takes?(value), do: calls(ctx, at.method), else: []
    room = room(at, calls)

    above =
      for {caller, arguments, line} <- calls,
          room > 0,
          inside = enter(at, caller, caller.id),
          inside != nil,
          place = if(lambda?(at.method), do: place, else: {caller, line}),
          passed = substitute(value, arguments),
          found <- places(ctx, passed, %{inside | room: room}, place, path),
          do: found

    if above == [], do: for(text <- own, do: {text, Enum.reverse(path)}), else: above
  end

  # The values of the branches, so that one that no caller passes is told
  # apart from one that they do.
  defp alternatives(value) do
    Enum.reduce(value, [[]], fn part, done ->
      options = with {:one_of, values} <- part, do: Enum.flat_map(values, &alternatives/1)
      options = if is_list(options), do: options, else: [[part]]
      for {d, v} <- pairs(done, options), uniq: true, do: Addresses.join(d, v)
    end)
  end

  defp lambda?(method), do: String.contains?(method.key, "#lambda$")

  # Whether a value has a parameter of the method somewhere in it.
  defp takes?({:parameter, _}), do: true
  defp takes?(part) when is_tuple(part), do: part |> Tuple.to_list() |> takes?()
  defp takes?(parts) when is_list(parts), do: Enum.any?(parts, &takes?/1)
  defp takes?(_other), do: false

  # The value with what a call passes in place of the parameters.
  defp substitute(nil, _arguments), do: nil

  defp substitute(value, arguments) do
    value
    |> Enum.flat_map(fn
      {:parameter, i} -> Enum.at(arguments, i) || [:unknown]
      {kind, values} when kind in [:one_of, :list] -> [{kind, each(values, arguments)}]
      {kind, value} when kind in [:element, :called] -> [{kind, substitute(value, arguments)}]
      {kind, member, passed} -> [{kind, member, each(passed, arguments)}]
      part -> [part]
    end)
    |> then(&Addresses.join([], &1))
  end

  defp each(values, arguments), do: Enum.map(values, &substitute(&1, arguments))

  # A collection or a lambda is no text, nor is a class but by itself.
  defp plain([{:class, _}] = value), do: value

  defp plain(value) do
    value
    |> Enum.map(
      &if(is_tuple(&1) and elem(&1, 0) in [:list, :lambda, :class], do: :unknown, else: &1)
    )
    |> then(&Addresses.join([], &1))
  end

  # The values that a value of the method `at` stands for: texts, fields
  # and properties, collections and lambdas of such, and unknown parts.
  defp expand(ctx, value, at) do
    Enum.reduce(value, [[]], fn part, done ->
      for {d, v} <- pairs(done, options(ctx, part, at)), uniq: true, do: Addresses.join(d, v)
    end)
  end

  # Every combination, or, of too many, as many as it takes for each value
  # to be in one: a statement with ten optional conditions has a thousand
  # texts that say no more than two do.
  defp pairs(done, values) when length(done) * length(values) <= @max_combined,
    do: for(d <- done, v <- values, do: {d, v})

  defp pairs(done, values) do
    count = max(length(done), length(values))
    done |> Stream.cycle() |> Stream.zip(Stream.cycle(values)) |> Enum.take(count)
  end

  defp all(ctx, values, at), do: values |> Enum.flat_map(&expand(ctx, &1, at)) |> Enum.uniq()

  defp options(ctx, {:one_of, values}, at), do: all(ctx, values, at)

  defp options(ctx, {:parameter, i}, %{arguments: nil} = at), do: passed(ctx, i, at)
  defp options(_ctx, {:parameter, i}, at), do: found(at.arguments.(i))

  defp options(ctx, {:field, member} = field, at) do
    stored = if configured?(ctx, member), do: [], else: stored(ctx, member, at)
    if stored == [], do: [[field]], else: stored
  end

  defp options(ctx, {:result, member, arguments}, at),
    do: result(ctx, member, &given(ctx, Enum.at(arguments, &1), at), at)

  defp options(ctx, {:list, values}, at), do: [[{:list, all(ctx, values, at)}]]

  defp options(ctx, {:lambda, member, arguments}, at),
    do: [[{:lambda, member, Enum.map(arguments, &given(ctx, &1, at))}]]

  defp options(ctx, {:element, collection}, at) do
    elements =
      for [{:list, values}] <- expand(ctx, collection, at), value <- values, uniq: true, do: value

    found(elements)
  end

  defp options(ctx, {:called, supplier}, at) do
    values =
      for [{:lambda, member, arguments}] <- expand(ctx, supplier, at),
          value <- result(ctx, member, &Enum.at(arguments, &1), at),
          uniq: true,
          do: value

    found(values)
  end

  defp options(_ctx, part, _at), do: [[part]]

  # The values of an argument, `nil` for a primitive one.
  defp given(ctx, argument, at), do: argument && expand(ctx, argument, at)

  defp found(values) when values in [nil, []], do: [[:unknown]]
  defp found(values), do: values

  ## Results

  # What a method returns, where `arguments` gives the values of the
  # argument at an index. One that only
  # reads a field stays a property, which the configuration may name.
  defp result(ctx, {class, name, descriptor} = member, arguments, at) do
    values =
      for %Element{} = method <- [declared(ctx, member)],
          body <- cached(ctx, {:bodies, method.id}, fn -> Classes.bodies(ctx.java, method) end),
          inside = enter(at, body, body.id),
          inside != nil,
          %{returns: returns} <- [flow(ctx, body)],
          value <- all(ctx, returns, %{inside | arguments: arguments}),
          not match?([{:class, _}], value),
          uniq: true,
          do: value

    cond do
      Enum.any?(values, &(not match?([{:field, _}], &1) and &1 != [:unknown])) -> values
      String.starts_with?(descriptor, "()") -> [[property(class, name, descriptor)]]
      true -> found(values)
    end
  end

  defp property(class, name, descriptor),
    do: {:property, {class, Addresses.property_name(name), descriptor}}

  # The method that a call names, declared in its class or further up.
  defp declared(ctx, {class, name, descriptor}) do
    with %Element{} = type <- ctx.java.types[class] do
      Enum.find_value(Classes.hierarchy(ctx.java, type), fn t ->
        Enum.find(Classes.methods(ctx.java, t), &(Classes.signature(&1) == name <> descriptor))
      end)
    end
  end

  ## Fields

  defp stored(ctx, {class, name, _descriptor}, at) do
    for %Element{} = type <- [ctx.java.types[class]],
        t <- Classes.hierarchy(ctx.java, type),
        method <- Classes.methods(ctx.java, t),
        inside = enter(at, method, {:field, name}),
        inside != nil,
        %{writes: writes} <- [flow(ctx, method)],
        {{_, ^name, _}, value} <- writes,
        found <- expand(ctx, value, inside),
        Enum.any?(found, &says?(ctx, &1)),
        uniq: true,
        do: found
  end

  # Whether a part says something: not what the code or the configuration
  # does not tell. A class that a field holds or a method returns often
  # differs by subclass (`super(Order.class)`), so it says nothing.
  defp says?(_ctx, :unknown), do: false
  defp says?(_ctx, {:class, _}), do: false
  defp says?(ctx, {kind, member}) when kind in [:field, :property], do: configured?(ctx, member)
  defp says?(_ctx, _part), do: true

  ## Callers

  defp passed(ctx, index, at) do
    calls =
      for {caller, arguments, _line} <- calls(ctx, at.method),
          value = Enum.at(arguments, index),
          uniq: true,
          do: {caller, value}

    room = room(at, calls)

    values =
      for {caller, value} <- calls,
          room > 0,
          inside = enter(at, caller, caller.id),
          inside != nil,
          found <- expand(ctx, value, %{inside | room: room}),
          uniq: true,
          do: found

    found(values)
  end

  # What is left of `@max_wide` for the levels above these callers; the
  # callers of the method itself (no `room` yet) do not count.
  defp room(%{room: nil}, _calls), do: @max_wide
  defp room(at, calls), do: div(at.room, max(length(calls), 1))

  # The arguments and line of each call of the method, or of one further up
  # that it overrides, by the methods that the map has as their callers.
  defp calls(ctx, method),
    do: cached(ctx, {:calls, method.id}, fn -> find_calls(ctx, method) end)

  defp find_calls(ctx, method) do
    methods = [method | Classes.overridden(ctx.java, method)]
    ids = for m <- methods, id <- Map.get(ctx.callers, m.id, []), uniq: true, do: id

    for id <- Enum.sort(ids),
        %Element{type: "function"} = caller <- [ctx.by_id[id]],
        %{calls: calls, lambdas: lambdas} <- [flow(ctx, caller)],
        %{call: call, arguments: arguments} = site <- calls ++ lambdas,
        Enum.any?(methods, &names?(ctx, call, &1)),
        uniq: true,
        do: {caller, arguments, line(caller, call, site[:occurrence])}
  end

  # The line of a call, or of a lambda (no `occurrence`), as the control
  # flow of the method has it. A node names the method where it is
  # declared, and as `receiver` the class that it is called on.
  defp line(method, {class, name, descriptor}, occurrence) do
    nodes =
      for %{"kind" => "call", "method" => key} = node <- nodes(method.attributes["control_flow"]),
          [owner, signature] = String.split(key, "#", parts: 2),
          signature == name <> descriptor and (node["receiver"] || owner) == class,
          node["lambda"] != nil == (occurrence == nil),
          do: node

    case Enum.at(nodes, occurrence || 0) do
      %{"line" => line} when is_integer(line) and line > 0 -> line
      _ -> nil
    end
  end

  defp nodes(%{"nodes" => nodes}) when is_list(nodes), do: nodes
  defp nodes(_none), do: []

  # Whether a call names the method: in its class, or in one below that
  # inherits it.
  defp names?(ctx, {class, name, descriptor}, method) do
    [owner, signature] = String.split(method.key, "#", parts: 2)

    signature == name <> descriptor and
      (class == owner or
         (name != "<init>" and ctx.java.types[class] != nil and
            Enum.any?(Classes.hierarchy(ctx.java, ctx.java.types[class]), &(&1.key == owner))))
  end

  # One level further, in `method`; nil where that ends or turns around.
  defp enter(at, method, step) do
    if at.levels > 0 and step not in at.seen,
      do: %{at | method: method, arguments: nil, levels: at.levels - 1, seen: [step | at.seen]}
  end

  ## Code

  # What a method does with texts (`t:SdmapJavaArchive.TextFlow.t/0`), or
  # nil if its code is not known.
  defp flow(ctx, method) do
    with %Element{} = class <- class(ctx, method) do
      Map.get(flows(ctx, class), Classes.signature(method))
    end
  end

  defp class(ctx, method),
    do: ctx.by_id[method.parent] || ctx.java.types[hd(String.split(method.key, "#"))]

  defp flows(ctx, class), do: cached(ctx, {:flows, class.id}, fn -> read_flows(ctx, class) end)

  defp read_flows(ctx, class) do
    with {:ok, bytes} <- ctx.read.(class),
         {:ok, parsed} <- ClassFile.parse(bytes, text_flow: true) do
      for m <- parsed.methods, m.text_flow, into: %{}, do: {m.name <> m.descriptor, m.text_flow}
    else
      _ -> %{}
    end
  end

  defp configured?(ctx, member), do: cached(ctx, {:known, member}, fn -> ctx.known?.(member) end)

  # What many values ask for again and again.
  defp cached(ctx, key, fun) do
    key = {__MODULE__, ctx.cache, key}

    case Process.get(key) do
      {:cached, value} ->
        value

      nil ->
        value = fun.()
        Process.put(key, {:cached, value})
        value
    end
  end
end
