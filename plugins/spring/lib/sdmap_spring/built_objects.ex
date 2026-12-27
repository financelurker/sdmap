# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.BuiltObjects do
  @moduledoc """
  The objects of Spring's AOP that code or Spring XML builds, such as an
  `Advisor` with its pointcut, each with its class and the calls made on it:

      var pointcut = new AspectJExpressionPointcut();
      pointcut.setExpression("within(com.shop..*)");
      return new DefaultPointcutAdvisor(pointcut, new Audit());

  is an object of `DefaultPointcutAdvisor` with one call, `<init>`, whose
  first argument is an object of `AspectJExpressionPointcut` with the calls
  `<init>` and `setExpression`. The same bean in XML gives the same: a
  `<property name="expression">` is the call `setExpression`, and
  `<constructor-arg>`s are the arguments of `<init>`.

  An argument that is an object is resolved when `object/2` asks for it: an
  object that the method creates, the lambda or method reference that it
  writes, what a method of the map returns for the arguments that it is
  given, a field that the class writes
  once, and a parameter or a `ref` by the bean that is injected there.
  Values come from the bytecode as `SdmapJavaArchive.Addresses` reads them.
  What is not one certain value is `:unknown`.
  """

  alias SdmapJavaArchive.ClassFile
  alias SdmapSdk.Element
  alias SdmapSpring.{Beans, Java, Proxied, Registrations, XmlAop}

  @aop "org.springframework.aop."
  @aop_path "org/springframework/aop/"
  @max_steps 20

  @typedoc """
  An argument: a constant, or an object that `object/2` resolves, such as
  one of a method, with the arguments of its call if that is known.
  """
  @type argument ::
          {:text, String.t()}
          | {:texts, [String.t()]}
          | {:int, integer()}
          | {:class, String.t()}
          | {:origin, {Element.t(), [argument()] | nil}, map()}
          | {:xml, SdmapXml.element()}
          | {:ref, String.t()}
          | :unknown

  @typedoc """
  An object: of a class with the calls made on it, in order; what a static
  method or field of a library gives; a lambda, as its function; or what a
  method of an object of Spring's AOP gives, such as `getProxy`.
  """
  @type object ::
          {:built, String.t(), [{String.t(), [argument()]}]}
          | {:static, String.t(), [argument()]}
          | {:lambda, Element.t()}
          | {:result, String.t(), object()}
          | :unknown

  @typedoc "What `context/5` makes."
  @type context :: map()

  @doc """
  The context for `classes`, whose bytecode `read` gives: that of `building`,
  the classes with the methods that build objects, is read for the values
  that they pass to methods called one of `names`.
  """
  @spec context(Java.t(), [Element.t()], Proxied.t(), {[Element.t()], [String.t()]}, function()) ::
          context()
  def context(java, classes, proxied, {building, names}, read) do
    own = for c <- classes, String.starts_with?(super_name(c), @aop), do: c.key
    makers = for c <- classes, m <- Java.methods(java, c), Beans.bean_method?(java, m), do: m

    %{
      java: java,
      sites: Map.new(building, &{&1.key, sites(java, &1, targets(java, &1, own, names), read)}),
      by_type: Enum.group_by(makers, & &1.attributes["returns"]),
      by_name: Map.new(makers, &{Registrations.bean_name(&1), &1}),
      beans:
        for(%{kind: :class} = b <- proxied.beans, {n, _} <- b.names, into: %{}, do: {n, b.class}),
      xml:
        for(
          {_, %{name: "bean", attrs: %{"id" => id}} = e, _} <- java.xml_aop,
          into: %{},
          do: {id, e}
        )
    }
  end

  defp super_name(class), do: class.attributes["super"] || ""

  # The calls with one of the names in the class, on what the bytecode names.
  defp targets(java, class, own, names) do
    for m <- Java.methods(java, class),
        %{"method" => key} = node <- nodes(m),
        [owner, rest] = String.split(key, "#", parts: 2),
        name = rest |> String.split("(") |> hd(),
        # What builds the object, and helpers that are given its values.
        (name in names and (String.starts_with?(owner, @aop) or owner in own)) or
          (owner == class.key and String.contains?(rest, ")L" <> @aop_path)),
        uniq: true,
        do: {node["receiver"] || owner, name}
  end

  defp sites(java, class, targets, read) do
    with [_ | _] <- targets,
         {:ok, bytes} <- read.(class),
         {:ok, parsed} <- ClassFile.parse(bytes, addresses: targets) do
      addresses = Map.new(parsed.methods, &{&1.name <> &1.descriptor, &1.addresses})

      Map.new(
        Java.methods(java, class),
        &{&1.id, at_nodes(&1, addresses[Java.signature(&1)] || [])}
      )
    else
      _ -> %{}
    end
  end

  # The sites by the numbers of their nodes: the calls of one method come in
  # the same order in both.
  defp at_nodes(method, sites) do
    numbers =
      for {%{"method" => key} = node, n} <- Enum.with_index(nodes(method)),
          [owner, signature] = String.split(key, "#", parts: 2) do
        {{node["receiver"] || owner, signature}, n}
      end
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    sites
    |> Enum.group_by(fn %{call: {owner, name, descriptor}} -> {owner, name <> descriptor} end)
    |> Enum.flat_map(fn {call, sites} -> Enum.zip(numbers[call] || [], sites) end)
    |> Map.new()
  end

  @doc "The object that a method returns, if it returns one."
  @spec returned(context(), Element.t()) :: object()
  def returned(ctx, method), do: returned(ctx, {method, nil}, @max_steps)

  defp returned(ctx, {method, _given} = frame, steps) do
    case for(%{"kind" => "return", "value" => value} <- nodes(method), do: value) do
      [value] -> object(ctx, {:origin, frame, value}, steps)
      _ -> :unknown
    end
  end

  @doc "An object of a class of the map, with the calls of its constructor."
  @spec of_class(context(), Element.t()) :: object()
  def of_class(ctx, class) do
    calls =
      for m <- Java.methods(ctx.java, class),
          Java.method_name(m) == "<init>",
          {node, n} <- Enum.with_index(nodes(m)),
          node["constructor"] == true or node["on"] == %{"this" => true},
          is_binary(node["method"]),
          do: {called(node), arguments(ctx, {m, nil}, node, n)}

    {:built, class.key, calls}
  end

  @doc "The object of a `<bean>`."
  @spec of_xml(context(), SdmapXml.element()) :: object()
  def of_xml(ctx, %{attrs: %{"class" => class} = attrs} = bean)
      when not is_map_key(attrs, "factory-method") do
    given =
      for %{name: "constructor-arg"} = e <- bean.children,
          do: {XmlAop.integer(e.attrs["index"]), xml_argument(e)}

    given = given |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))

    set =
      for %{name: "property", attrs: %{"name" => name}} = e <- bean.children,
          do: {setter(name), [xml_argument(e)]}

    # `p:expression="…"` and `p:advice-ref="…"`.
    short =
      for {name, value} <- Enum.sort(attrs), name not in ~w(class id name scope order) do
        case String.split(name, "-ref") do
          [name, ""] -> {setter(name), [{:ref, value}]}
          _ -> {setter(name), [{:text, value}]}
        end
      end

    own =
      case ctx.java.types[class] && of_class(ctx, ctx.java.types[class]) do
        {:built, _, calls} -> calls
        nil -> []
      end

    {:built, class, own ++ [{"<init>", given} | set ++ short]}
  end

  def of_xml(_ctx, _bean), do: :unknown

  defp setter(<<first::utf8, rest::binary>>), do: "set" <> String.upcase(<<first::utf8>>) <> rest
  defp setter(name), do: name

  defp xml_argument(%{attrs: %{"value" => value}}), do: {:text, value}
  defp xml_argument(%{attrs: %{"ref" => name}}), do: {:ref, name}

  defp xml_argument(%{children: children}) do
    case children do
      [%{name: "bean"} = bean | _] ->
        {:xml, bean}

      [%{name: "ref", attrs: %{"bean" => name}} | _] ->
        {:ref, name}

      [%{name: "value", text: text} | _] ->
        {:text, String.trim(text)}

      [%{name: list, children: values} | _] when list in ~w(list set array) ->
        {:texts, for(%{name: name} = v <- values, name in ~w(value idref ref), do: item(v))}

      _ ->
        :unknown
    end
  end

  defp item(%{name: "value", text: text}), do: String.trim(text)
  defp item(%{attrs: attrs}), do: attrs["bean"] || ""

  @doc """
  Whether an argument is an object that is made just there, by `new` or by a
  `<bean>` within the property, and not one that is known elsewhere.
  """
  @spec inline?(argument()) :: boolean()
  def inline?({:xml, _bean}), do: true

  def inline?({:origin, {method, _}, %{"node" => n}}),
    do: match?(%{"kind" => "create"}, Enum.at(nodes(method), n))

  def inline?(_argument), do: false

  @doc "The first argument of the last call with one of the names."
  @spec last([{String.t(), [argument()]}], [String.t()]) :: argument() | nil
  def last(calls, names) do
    Enum.reduce(calls, nil, fn {name, arguments}, found ->
      if name in names, do: List.first(arguments, :unknown), else: found
    end)
  end

  @doc "Whether the setter is given `true`."
  @spec true?([{String.t(), [argument()]}], String.t()) :: boolean()
  def true?(calls, setter), do: last(calls, [setter]) in [{:int, 1}, {:text, "true"}]

  @doc """
  All texts that the calls with one of the names are given: each setter
  replaces those before, `add…` adds one; nil if the code computes one.
  """
  @spec texts([{String.t(), [argument()]}], [String.t()]) :: [String.t()] | nil
  def texts(calls, names) do
    for {name, [argument | _]} <- calls, name in names, reduce: [] do
      before ->
        given = given_texts(name, argument)
        if String.starts_with?(name, "add"), do: before && given && before ++ given, else: given
    end
  end

  defp given_texts(_name, {:texts, texts}), do: texts

  # XML writes several with commas between them.
  defp given_texts(name, {:text, text}),
    do: if(String.ends_with?(name, "s"), do: split(text), else: [text])

  defp given_texts(_name, _argument), do: nil

  defp split(text), do: text |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

  @doc "The object that an argument is."
  @spec object(context(), argument()) :: object()
  def object(ctx, argument), do: object(ctx, argument, @max_steps)

  defp object(_ctx, _argument, 0), do: :unknown
  defp object(ctx, {:xml, bean}, _steps), do: of_xml(ctx, bean)

  defp object(ctx, {:ref, name}, steps) do
    case ctx do
      %{xml: %{^name => bean}} -> of_xml(ctx, bean)
      %{by_name: %{^name => method}} -> returned(ctx, {method, nil}, steps - 1)
      %{beans: %{^name => class}} -> of_class(ctx, class)
      _ -> :unknown
    end
  end

  defp object(ctx, {:origin, {method, _} = frame, %{"node" => n}}, steps),
    do: made(ctx, frame, Enum.at(nodes(method), n), n, steps)

  defp object(ctx, {:origin, {_method, [_ | _] = given}, %{"parameter" => i}}, steps),
    do: object(ctx, Enum.at(given, i), steps - 1)

  # Spring gives beans to `@Bean` methods and constructors.
  defp object(ctx, {:origin, {method, nil}, %{"parameter" => i}}, steps) do
    type = Enum.at(method.attributes["parameters"] || [], i)
    name = Enum.at(method.attributes["parameter_names"] || [], i)

    if Beans.bean_method?(ctx.java, method) or Java.method_name(method) == "<init>",
      do: injected(ctx, type, name, steps),
      else: :unknown
  end

  defp object(ctx, {:origin, {method, _}, %{"field" => field, "of" => %{"this" => true}}}, steps) do
    class = ctx.java.types[method.key |> String.split("#") |> hd()]

    writes =
      for m <- Java.methods(ctx.java, class),
          %{"kind" => "write", "field" => ^field} = node <- nodes(m),
          do: {m, node["value"]}

    case writes do
      [{m, %{} = value}] ->
        object(ctx, {:origin, {m, nil}, value}, steps - 1)

      [] ->
        fields = class.attributes["fields"] || []
        injected(ctx, Enum.find_value(fields, &(&1["name"] == field && &1["type"])), field, steps)

      _ ->
        :unknown
    end
  end

  defp object(_ctx, {:origin, _frame, %{"static" => field}}, _steps), do: {:static, field, []}
  defp object(_ctx, _argument, _steps), do: :unknown

  # What Spring injects for a type: the bean of the class, or what the only
  # `@Bean` method of the type, or the one with the name, makes.
  defp injected(ctx, type, name, steps) do
    makers = ctx.by_type[type] || []

    case {makers, Enum.filter(makers, &(Registrations.bean_name(&1) == name)),
          ctx.java.types[type]} do
      {[maker], _, _} -> returned(ctx, {maker, nil}, steps - 1)
      {_, [maker], _} -> returned(ctx, {maker, nil}, steps - 1)
      {[], _, %Element{attributes: %{"kind" => "class"}} = class} -> of_class(ctx, class)
      _ -> :unknown
    end
  end

  defp made(ctx, frame, %{"kind" => "create", "class" => class} = node, n, _steps) do
    own =
      case ctx.java.types[class] && of_class(ctx, ctx.java.types[class]) do
        {:built, _, calls} -> calls
        nil -> []
      end

    {:built, class, own ++ [{"<init>", arguments(ctx, frame, node, n)} | calls_on(ctx, frame, n)]}
  end

  defp made(ctx, _frame, %{"lambda" => true, "method" => key}, _n, _steps) do
    case Java.method(ctx.java, key) do
      %Element{} = function -> {:lambda, function}
      nil -> :unknown
    end
  end

  defp made(ctx, frame, %{"kind" => "call", "method" => key} = node, n, steps) do
    case {Java.method(ctx.java, key), fluent?(node)} do
      {%Element{} = callee, _} ->
        returned(ctx, {callee, arguments(ctx, frame, node, n)}, steps - 1)

      {nil, true} ->
        object(ctx, {:origin, frame, node["on"]}, steps - 1)

      {nil, false} when is_map_key(node, "on") ->
        given_by(ctx, frame, node, steps)

      {nil, false} ->
        {:static, key |> String.split("(") |> hd(), arguments(ctx, frame, node, n)}
    end
  end

  defp made(_ctx, _frame, _node, _n, _steps), do: :unknown

  defp given_by(ctx, frame, %{"method" => @aop <> _, "on" => %{} = on} = node, steps),
    do: {:result, called(node), object(ctx, {:origin, frame, on}, steps - 1)}

  defp given_by(_ctx, _frame, _node, _steps), do: :unknown

  # A method of Spring's AOP that returns the object it is called on.
  defp fluent?(%{"method" => @aop <> _ = key, "on" => %{}}) do
    [owner, rest] = String.split(key, "#", parts: 2)
    String.ends_with?(rest, ")L" <> String.replace(owner, ".", "/") <> ";")
  end

  defp fluent?(_node), do: false

  # The calls on the object of node `n`, also in a chain.
  defp calls_on(ctx, {method, _} = frame, n) do
    {_same, calls} =
      for {node, i} <- Enum.with_index(nodes(method)),
          is_binary(node["method"]),
          reduce: {MapSet.new([n]), []} do
        {same, calls} ->
          if get_in(node, ["on", "node"]) in same,
            do: {also(same, node, i), [{called(node), arguments(ctx, frame, node, i)} | calls]},
            else: {same, calls}
      end

    Enum.reverse(calls)
  end

  defp also(same, node, i), do: if(fluent?(node), do: MapSet.put(same, i), else: same)

  defp called(%{"method" => key}),
    do: key |> String.split("#", parts: 2) |> List.last() |> String.split("(") |> hd()

  defp arguments(ctx, {method, _} = frame, node, n) do
    from = node["from"] || []
    class = method.key |> String.split("#") |> hd()

    case ctx.sites[class][method.id][n] do
      %{arguments: values, details: details} ->
        values
        |> Enum.zip(details)
        |> Enum.with_index(fn {value, detail}, i ->
          argument(value, detail, Enum.at(from, i), frame)
        end)

      nil ->
        Enum.map(from, &argument(nil, nil, &1, frame))
    end
  end

  defp argument(_value, {:class, class}, _origin, _frame), do: {:class, class}
  defp argument(_value, {:int, n}, _origin, _frame), do: {:int, n}
  defp argument([{:text, text}], _detail, _origin, _frame), do: {:text, text}

  defp argument(_value, {:array, values}, _origin, _frame) do
    if Enum.all?(values, &match?([{:text, _}], &1)),
      do: {:texts, for([{:text, text}] <- values, do: text)},
      else: :unknown
  end

  defp argument(_value, _detail, %{"parameter" => i}, {_method, [_ | _] = given}),
    do: Enum.at(given, i)

  defp argument(_value, _detail, %{} = origin, frame), do: {:origin, frame, origin}
  defp argument(_value, _detail, _origin, _frame), do: :unknown

  defp nodes(%Element{attributes: %{"control_flow" => %{"nodes" => nodes}}}) when is_list(nodes),
    do: nodes

  defp nodes(_method), do: []
end
