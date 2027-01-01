# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Reflection do
  @moduledoc """
  What calls by reflection run, where the code names it plainly.

    * `Order.class.getMethod("save").invoke(order)`, and the same through a
      `MethodHandle`: the methods of that name.
    * `Class.forName("a.Order").getDeclaredConstructor().newInstance()`:
      an object of the class (a `create` node). A parameter that holds the
      class has the ones that the callers in the source pass for it.
    * `if (m.isAnnotationPresent(On.class)) m.invoke(o)` over the methods
      of a class that the code names: each method with the annotation.
    * `ServiceLoader.load(Port.class)`: the objects that it gives are of
      the classes that `META-INF/services` names (`objects`).
    * A call on what `Proxy.newProxyInstance` gives runs its handler and
      nothing else, also if a method returns the proxy or a field that only
      gets this one keeps it. In the handler, `method.invoke(target, args)`
      calls the methods that the code calls on its proxies on `target`.
    * `server.registerMBean(new Cache(), name)`: the operations that the
      interface `CacheMBean` declares.

  The class of a value comes from a class constant, a constant name, or
  `getClass()` of an object that the method creates. Anything else stays
  as it is: a call with `indirect: true`. Nothing is loaded or run.
  """

  alias SdmapJavaArchive.Descriptor

  @max_depth 6
  @declares ["java.lang.Class#getMethod(", "java.lang.Class#getDeclaredMethod("]
  @finds "java.lang.invoke.MethodHandles$Lookup#find"
  @named ["java.lang.Class#forName(", "java.lang.ClassLoader#loadClass("]
  @constructors [
    "java.lang.Class#getConstructor(",
    "java.lang.Class#getDeclaredConstructor(",
    "java.lang.invoke.MethodHandles$Lookup#findConstructor("
  ]
  # Named after the type of the object in the code.
  @class_of "#getClass()Ljava/lang/Class;"
  @scans ["java.lang.Class#getMethods(", "java.lang.Class#getDeclaredMethods("]
  @annotated ~r/^java\.lang\.reflect\.\w+#(isAnnotationPresent|get(Declared)?Annotation)\(/
  @loads "java.util.ServiceLoader#load("
  @gives ~r/^java\.util\.(ServiceLoader(\$Provider)?|Iterator|Optional)#(iterator|next|findFirst|get|orElse\w*)\(/
  @registers ".MBeanServer#registerMBean("
  @proxy "java.lang.reflect.Proxy#newProxyInstance("
  @invokes "java.lang.reflect.Method#invoke("
  @handles {"invoke",
            "(Ljava/lang/Object;Ljava/lang/reflect/Method;[Ljava/lang/Object;)Ljava/lang/Object;"}
  # What gets the keys of a map.
  @keyed ~r/^java\.util\.(concurrent\.)?\w*Map#(entry|get|of|put|putIfAbsent)\(/
  # What has values in a node or an edge.
  @valued ~w(on of value from same_as throws_if when)
  @instruction ~w(arguments from handed indirect on plain_result standard_library)

  @doc """
  The classes with what such calls run in their control flows. A node that
  runs other methods than its instruction names has their keys as
  `"reached"`, several or possible ones as `"handed"` too; the caller links
  them. A flow lists as `"replaced"` the methods that its nodes no longer
  call. `services` maps an interface to the classes that the artifact names
  as its providers. Class constants lose their `"class"` (see
  `SdmapJavaArchive.ControlFlow`), but for the keys of maps: no other code reads it.
  """
  @spec resolve([class], %{String.t() => [String.t()]}) :: [class]
        when class: %{:name => String.t(), :methods => [map()], optional(atom()) => term()}
  def resolve(classes, services) do
    flows =
      for class <- classes,
          %{control_flow: %{"nodes" => nodes} = flow} = m <- class.methods,
          into: %{} do
        {key(class, m),
         %{class: class.name, nodes: List.to_tuple(nodes), static: flow["static_writes"] || []}}
      end

    nodes = Stream.flat_map(flows, fn {_key, flow} -> Tuple.to_list(flow.nodes) end)

    if Enum.any?(nodes, &entry?/1) do
      known = %{
        classes: Map.new(classes, &{&1.name, &1}),
        flows: flows,
        services: services,
        passed: passed(flows),
        written: written(flows)
      }

      proxied = if Enum.any?(nodes, &calls?(&1, @proxy)), do: proxied(known), else: %{}
      known = Map.merge(known, %{proxied: proxied, forwarded: forwarded(proxied, known)})

      each_flow(classes, fn flow, key -> flow |> followed(at(key, known)) |> plain() end)
    else
      each_flow(classes, fn flow, _key -> plain(flow) end)
    end
  end

  defp each_flow(classes, fun) do
    for class <- classes,
        do: %{class | methods: Enum.map(class.methods, &with_flow(&1, key(class, &1), fun))}
  end

  defp with_flow(%{control_flow: %{"nodes" => _} = flow} = method, key, fun),
    do: %{method | control_flow: fun.(flow, key)}

  defp with_flow(method, _key, _fun), do: method

  defp key(class, method), do: "#{class.name}##{method.name}#{method.descriptor}"

  defp entry?(node),
    do: node["indirect"] == true or calls?(node, @loads) or registers?(node)

  defp calls?(%{"method" => key}, prefix) when is_binary(key),
    do: String.starts_with?(key, prefix)

  defp calls?(_node, _prefix), do: false

  # The packages first: a regular expression takes longer, and this is asked
  # of every call.
  defp gives?(key), do: String.starts_with?(key, "java.util.") and key =~ @gives

  defp registers?(%{"method" => key}) when is_binary(key), do: String.contains?(key, @registers)
  defp registers?(_node), do: false

  # The values that the calls in the source pass to each method, and those
  # that it writes to each field, each with the method that does.
  defp passed(flows) do
    entries =
      for {key, flow} <- flows,
          %{"method" => to, "from" => from} <- Tuple.to_list(flow.nodes),
          is_map_key(flows, to),
          do: {to, {key, from}}

    Enum.group_by(entries, &elem(&1, 0), &elem(&1, 1))
  end

  defp written(flows) do
    entries =
      for {key, flow} <- flows,
          %{"class" => class, "field" => field} = node <- Tuple.to_list(flow.nodes) ++ flow.static,
          node["kind"] in ["write", nil],
          do: {{class, field}, {key, node["value"]}}

    Enum.group_by(entries, &elem(&1, 0), &elem(&1, 1))
  end

  # The handler that each call on a proxy runs, by method and node.
  defp proxied(known) do
    for {key, flow} <- known.flows,
        at = at(key, known),
        {%{"kind" => "call", "method" => _, "on" => on} = node, i} <-
          Enum.with_index(Tuple.to_list(flow.nodes)),
        on != nil and not is_map_key(node, "lambda") and node["indirect"] != true,
        handler = handler(on, at, @max_depth),
        handler != nil,
        into: %{},
        do: {{key, i}, handler}
  end

  # The methods of the source that the code calls on the proxies of each
  # handler.
  defp forwarded(proxied, known) do
    called =
      for {{key, i}, handler} <- proxied,
          method = elem(known.flows[key].nodes, i)["method"],
          is_map_key(known.classes, method |> String.split("#") |> hd()),
          uniq: true,
          do: {handler, method}

    Enum.group_by(called, &elem(&1, 0), &elem(&1, 1))
  end

  # Where a value lies: the method, with its nodes.
  defp at(key, known), do: Map.merge(known.flows[key], %{key: key, known: known})

  defp followed(%{"nodes" => nodes} = flow, at) do
    new = nodes |> Enum.with_index() |> Enum.map(fn {node, i} -> node(node, i, at) end)

    if new == nodes do
      flow
    else
      left = MapSet.new(new, & &1["method"])
      replaced = for %{"method" => m} <- nodes, m not in left, uniq: true, do: m
      Map.merge(flow, %{"nodes" => new, "replaced" => replaced})
    end
  end

  defp node(%{"kind" => "call", "method" => key} = node, i, at)
       when is_binary(key) and not is_map_key(node, "lambda") do
    cond do
      node["indirect"] == true ->
        indirect(node, at)

      calls?(node, @loads) or gives?(key) ->
        given(node, at)

      registers?(node) ->
        maybe(node, operations(node["from"], at))

      handler = at.known.proxied[{at.key, i}] ->
        node
        |> Map.drop(@instruction)
        |> Map.merge(%{"method" => handler, "reached" => [handler]})
        |> Map.merge(on_lambda(node["on"], at))

      true ->
        node
    end
  end

  defp node(node, _i, _at), do: node

  defp indirect(%{"method" => @proxy <> _} = node, at),
    do: if(handles(arg(node, 2), at), do: Map.delete(node, "indirect"), else: node)

  defp indirect(node, at) do
    case {methods(node["on"], at), new_classes(node["on"], at)} do
      {[], []} -> forward(node, at) || maybe(node, scanned(at))
      {[method], _} -> invoked(node, method)
      {[_ | _] = methods, _} -> maybe(node, methods)
      {[], classes} -> created(node, classes, at)
    end
  end

  # In the handler of a proxy, `method.invoke(target, args)` calls on the
  # target what the code calls on the proxy. Classes may override it.
  defp forward(%{"on" => %{"parameter" => n}} = node, at) do
    with true <- calls?(node, @invokes),
         [_ | _] = methods <- at.known.forwarded[at.key],
         ^n <- parameters(at.key) - 2 do
      node =
        case methods do
          [method] -> invoked(node, method)
          several -> maybe(node, several)
        end

      Map.put(node, "dispatch", true)
    else
      _ -> nil
    end
  end

  defp forward(_node, _at), do: nil

  # Of a handler, also as a lambda, `Method` is the last but one.
  defp parameters(key) do
    {:ok, {types, _returns}} = Descriptor.method("(" <> (key |> String.split("(") |> List.last()))
    length(types)
  end

  # `method.invoke(object, …)` is a call of the method on the object.
  defp invoked(node, method) do
    on =
      case node["from"] do
        [%{"constant" => _} | _] -> %{}
        [%{} = object | _] -> %{"on" => object}
        _ -> %{}
      end

    node
    |> Map.drop(@instruction)
    |> Map.merge(%{"method" => method, "reached" => [method]})
    |> Map.merge(on)
  end

  defp maybe(node, []), do: node

  defp maybe(node, methods) do
    methods = methods |> Enum.uniq() |> Enum.sort()
    node |> Map.delete("indirect") |> Map.merge(%{"handed" => methods, "reached" => methods})
  end

  defp created(node, [class], at) do
    create = node |> Map.drop(@instruction) |> Map.merge(%{"kind" => "create", "class" => class})

    case named(class, "<init>", at) do
      [constructor] -> Map.merge(create, %{"method" => constructor, "reached" => [constructor]})
      several -> create |> Map.delete("method") |> maybe(several)
    end
  end

  defp created(node, classes, at) do
    node
    |> maybe(Enum.flat_map(classes, &named(&1, "<init>", at)))
    |> Map.put("objects", for(class <- classes, do: %{"class" => class}))
  end

  # The methods that a `Method` or a `MethodHandle` stands for.
  defp methods(%{"node" => i}, at) do
    node = elem(at.nodes, i)

    {classes, name} =
      cond do
        Enum.any?(@declares, &calls?(node, &1)) ->
          {classes(node["on"], at), arg(node, 0)}

        calls?(node, @finds) and not calls?(node, @finds <> "Constructor") ->
          {classes(arg(node, 0), at), arg(node, 1)}

        true ->
          {[], nil}
      end

    if name = text(name), do: Enum.flat_map(classes, &named(&1, name, at)), else: []
  end

  defp methods(_value, _at), do: []

  # The classes whose objects `newInstance()` on a value makes.
  defp new_classes(%{"node" => i} = value, at) do
    node = elem(at.nodes, i)

    cond do
      not Enum.any?(@constructors, &calls?(node, &1)) -> classes(value, at)
      calls?(node, @finds) -> classes(arg(node, 0), at)
      true -> classes(node["on"], at)
    end
  end

  defp new_classes(value, at), do: classes(value, at)

  # The classes of the source that a value of type `Class` is, if all are
  # known.
  defp classes(value, at, depth \\ @max_depth) do
    found = if depth > 0, do: class_names(value, at, depth - 1), else: []
    if Enum.all?(found, &is_map_key(at.known.classes, &1)), do: Enum.uniq(found), else: []
  end

  defp class_names(%{"class" => class}, _at, _depth), do: [class]

  defp class_names(%{"parameter" => n}, at, depth) do
    passed =
      for {key, from} <- at.known.passed[at.key] || [],
          do: classes(Enum.at(from, n), at(key, at.known), depth)

    if [] in passed, do: [], else: passed |> List.flatten() |> Enum.sort()
  end

  defp class_names(%{"node" => i}, at, depth) do
    node = elem(at.nodes, i)

    cond do
      Enum.any?(@named, &calls?(node, &1)) ->
        node |> arg(0) |> text() |> List.wrap()

      calls?(node, "java.lang.Class#asSubclass(") ->
        classes(node["on"], at, depth)

      is_binary(node["method"]) and String.ends_with?(node["method"], @class_of) ->
        List.wrap(object_class(node["on"], at))

      true ->
        []
    end
  end

  defp class_names(_value, _at, _depth), do: []

  defp object_class(%{"node" => i}, at) do
    case elem(at.nodes, i) do
      %{"kind" => "create", "class" => class} -> class
      _ -> nil
    end
  end

  defp object_class(_value, _at), do: nil

  defp arg(node, n), do: Enum.at(node["from"] || [], n)

  # A constant text as the source has it, without escapes.
  defp text(%{"constant" => "\"" <> rest}) do
    text = String.trim_trailing(rest, "\"")
    if String.contains?(text, ["\\", "…"]), do: nil, else: text
  end

  defp text(_value), do: nil

  # The methods of a name that a class declares or else inherits.
  defp named(class, name, at), do: inherited(class, at, &(&1.name == name))

  defp inherited(class, at, wanted?), do: own(at.known.classes[class], at, wanted?)

  defp own(nil, _at, _wanted?), do: []

  defp own(class, at, wanted?) do
    methods = for m <- class.methods, wanted?.(m) and "bridge" not in m.access, do: key(class, m)

    if methods == [] and class.super != class.name,
      do: inherited(class.super, at, wanted?),
      else: methods
  end

  # The methods with an annotation that the code asks for, in the classes
  # whose methods it goes through.
  defp scanned(at) do
    nodes = Tuple.to_list(at.nodes)

    annotations =
      for %{"method" => key} = node <- nodes,
          is_binary(key) and key =~ @annotated,
          class <- class_names(arg(node, 0), at, 1),
          do: class

    for node <- nodes,
        Enum.any?(@scans, &calls?(node, &1)),
        class <- classes(node["on"], at),
        method <- at.known.classes[class].methods,
        Enum.any?(method.annotations, &(&1["type"] in annotations)),
        do: key(at.known.classes[class], method)
  end

  # What a `ServiceLoader`, or what a call takes out of it, gives.
  defp given(node, at) do
    case providers(node, at, @max_depth) do
      [] -> node
      classes -> Map.put(node, "objects", for(class <- classes, do: %{"class" => class}))
    end
  end

  defp providers(_node, _at, 0), do: []

  defp providers(%{"method" => key} = node, at, depth) when is_binary(key) do
    if calls?(node, @loads) do
      services = for service <- classes(arg(node, 0), at), do: at.known.services[service] || []
      found = services |> List.flatten() |> Enum.uniq() |> Enum.sort()
      if Enum.all?(found, &is_map_key(at.known.classes, &1)), do: found, else: []
    else
      with true <- key =~ @gives,
           %{"node" => i} <- node["on"],
           do: providers(elem(at.nodes, i), at, depth - 1),
           else: (_ -> [])
    end
  end

  defp providers(_node, _at, _depth), do: []

  # The operations of a management bean: what its management interface
  # declares.
  defp operations([object | _], at) do
    with class when class != nil <- object_class(object, at),
         %{interfaces: interfaces} <- at.known.classes[class] do
      for interface <- interfaces,
          interface == class <> "MBean" or String.ends_with?(interface, "MXBean"),
          %{methods: methods} <- [at.known.classes[interface]],
          operation <- methods,
          Map.get(operation, :property) == nil,
          same? = &({&1.name, &1.descriptor} == {operation.name, operation.descriptor}),
          to <- inherited(class, at, &(same?.(&1) and Map.get(&1, :property) == nil)),
          do: to
    else
      _ -> []
    end
  end

  defp operations(_from, _at), do: []

  # A lambda that the same method gives the proxy is what the call is made
  # on, like in `Runnable r = () -> a(); r.run()`.
  defp on_lambda(%{"node" => i}, at) do
    proxy = elem(at.nodes, i)

    with true <- calls?(proxy, @proxy),
         %{"node" => j} = handler <- arg(proxy, 2),
         %{"lambda" => true} <- elem(at.nodes, j),
         do: %{"on" => handler},
         else: (_ -> %{})
  end

  defp on_lambda(_value, _at), do: %{}

  defp handler(_value, _at, 0), do: nil

  defp handler(%{"node" => i}, at, depth) do
    node = elem(at.nodes, i)

    cond do
      calls?(node, @proxy) ->
        handles(arg(node, 2), at)

      node["kind"] == "call" and is_map_key(at.known.flows, node["method"]) ->
        from = at(node["method"], at.known)

        same(
          for(%{"kind" => "return"} = r <- Tuple.to_list(from.nodes), do: {from, r["value"]}),
          depth
        )

      true ->
        nil
    end
  end

  defp handler(%{"field" => field, "of" => %{"this" => true}} = value, at, depth),
    do: kept(value["in"] || at.class, field, at, depth)

  defp handler(%{"static" => static}, at, depth) do
    [class, field] = String.split(static, "#", parts: 2)
    kept(class, field, at, depth)
  end

  defp handler(_value, _at, _depth), do: nil

  # The handler in a field that only the source writes.
  defp kept(class, name, at, depth) do
    with %{fields: fields} <- at.known.classes[class],
         %{access: access} <- Enum.find(fields, &(&1.name == name)),
         true <- "private" in access or "final" in access do
      written = at.known.written[{class, name}] || []
      same(for({key, value} <- written, do: {at(key, at.known), value}), depth)
    else
      _ -> nil
    end
  end

  defp same(values, depth) do
    case values |> Enum.map(fn {at, value} -> handler(value, at, depth - 1) end) |> Enum.uniq() do
      [handler] -> handler
      _ -> nil
    end
  end

  defp handles(%{"node" => i} = value, at) do
    case elem(at.nodes, i) do
      %{"lambda" => true, "method" => key} -> if is_map_key(at.known.flows, key), do: key
      _ -> value |> object_class(at) |> invoke(at)
    end
  end

  defp handles(%{"this" => true}, at), do: invoke(at.class, at)
  defp handles(_value, _at), do: nil

  defp invoke(class, at),
    do: class |> inherited(at, &({&1.name, &1.descriptor} == @handles)) |> List.first()

  # The flow without the names of class constants. Most nodes have none and stay as they
  # are, which takes less time and memory than to make them anew.
  defp plain(flow) do
    for key <- ["nodes", "edges"], Enum.any?(flow[key], &named_at?/1), reduce: flow do
      flow -> %{flow | key => Enum.map(flow[key], &if(named_at?(&1), do: plain_at(&1), else: &1))}
    end
  end

  defp plain_at(at) do
    Map.new(at, fn
      {"from", values} -> {"from", if(keyed?(at), do: values, else: unnamed(values))}
      {key, value} when key in @valued -> {key, unnamed(value)}
      other -> other
    end)
  end

  defp keyed?(at), do: is_binary(at["method"]) and at["method"] =~ @keyed

  defp named_at?(at) do
    Enum.any?(@valued, fn key ->
      case at do
        %{^key => value} -> named?(value)
        _ -> false
      end
    end)
  end

  # Whether `unnamed/1` may change a value.
  defp named?(values) when is_list(values), do: Enum.any?(values, &named?/1)
  defp named?(%{"constant" => _} = value), do: is_map_key(value, "class")
  defp named?(%{"of" => of}), do: named?(of)
  defp named?(%{"tests" => tested}), do: named?(tested)
  defp named?(%{"computed" => values}), do: named?(values)
  defp named?(%{"one_of" => _}), do: true
  defp named?(_value), do: false

  defp unnamed(values) when is_list(values), do: Enum.map(values, &unnamed/1)
  defp unnamed(%{"constant" => text, "class" => _}), do: %{"constant" => text}
  defp unnamed(%{"of" => of} = value), do: %{value | "of" => unnamed(of)}
  defp unnamed(%{"tests" => tested} = asked), do: %{asked | "tests" => unnamed(tested)}
  defp unnamed(%{"computed" => values} = value), do: %{value | "computed" => unnamed(values)}

  defp unnamed(%{"one_of" => values}) do
    case values |> unnamed() |> Enum.uniq() do
      [one] -> one
      several -> %{"one_of" => several}
    end
  end

  defp unnamed(value), do: value
end
