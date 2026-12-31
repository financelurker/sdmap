# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.CodeValues do
  @moduledoc """
  What a text stands for that the code assembles, such as a URL or a
  resource location: where its parts come from in other methods
  (`trace/3`, by `SdmapJavaFlow.Texts`), and what a field or property
  stands for (`field_text/2`, for `SdmapJavaArchive.Addresses.render/2`):

    * a field with `@Value`, or one that a constructor stores a `@Value`
      parameter in, is the annotation's expression;
    * a field or property (a getter or a record's accessor) of a
      `@ConfigurationProperties` class is its key as a placeholder, such
      as `${app.export-dir}` for `getExportDir()` under the prefix `app`.

  The context holds the artifact's code (`SdmapSpring.Java`), a function
  that reads a class file, and, for `SdmapJavaFlow.Texts`, the callers of
  each method by its id (from the `calls` links, `callers_of/1`). The callers may be in
  any JAR of the map (`SdmapJavaArchive.Others`).
  """

  alias SdmapJavaArchive.{ClassFile, Descriptor}
  alias SdmapJavaFlow.{Classes, Texts}
  alias SdmapSpring.{Beans, EntityManager, Java}
  alias SdmapSpringConfig.Values

  @value "org.springframework.beans.factory.annotation.Value"

  @typedoc "Reads the class file of a class."
  @type read :: (SdmapSdk.Element.t() -> {:ok, binary()} | {:error, term()})

  @typedoc "The code, a reader of class files, the callers of each method, and what follows texts."
  @type context :: %{
          java: Java.t(),
          read: read(),
          callers: %{String.t() => [String.t()]},
          texts: Texts.context()
        }

  @doc "The ids of the methods that call each method, by its id, from the `calls` links."
  @spec callers_of([SdmapSdk.Link.t()]) :: %{String.t() => [String.t()]}
  def callers_of(links) do
    links
    |> Enum.filter(&(&1.type == "calls"))
    |> Enum.group_by(& &1.to, & &1.from)
  end

  @doc """
  The context for the artifact's code, a reader of class files, and the beans in
  the fields (`SdmapJavaFlow.Injection.in_fields/2`).
  """
  @spec context(Java.t(), read(), Classes.in_fields()) :: context()
  def context(java, read, beans \\ %{}) do
    configured = &configured(%{java: java, read: read}, &1)

    %{
      java: java,
      read: read,
      callers: java.callers,
      texts:
        Texts.context(
          java,
          java.all,
          java.callers,
          read,
          configured,
          beans,
          &EntityManager.gives/1
        )
    }
  end

  @doc """
  The context in which settings stand for the values of the configuration files
  (`SdmapJavaFlow.Texts.settled/2`), for texts that name no setting in the map, such as SQL.
  """
  @spec settled(context(), Values.t()) :: context()
  def settled(context, values),
    do: %{context | texts: Texts.settled(context.texts, &Values.texts(values, &1))}

  defp configured(_context, {:asked, call, texts}), do: SdmapSpringConfig.asked(call, texts)

  defp configured(%{java: java}, {method, index}) do
    annotations = Enum.at(method.attributes["parameter_annotations"] || [], index) || []
    value_of(java, annotations) || value_of(java, Java.annotations(method))
  end

  defp configured(context, member), do: field_text(context, member)

  @doc """
  A parsed method with the values of its `addresses` as `trace/3` follows
  them through the code, and with its method references among them
  (`SdmapJavaFlow.Texts.sites/3`).
  """
  @spec followed(context(), SdmapSdk.Element.t(), map()) :: map()
  def followed(context, method, m),
    do: Map.merge(m, %{addresses: Texts.sites(context.texts, method, m), address_references: []})

  @doc """
  The calls of `calls`, `{class, name}` each, in methods of one class, by the id of the
  method, as `followed/3` gives them. The class is read once.
  """
  @spec sites(context(), [SdmapSdk.Element.t()], [{String.t(), String.t()}]) :: %{
          String.t() => [SdmapJavaArchive.Addresses.site()]
        }
  def sites(_code, [], _calls), do: %{}

  def sites(code, [%{parent: parent} | _] = methods, calls) do
    with {:ok, bytes} <- code.read.(code.java.by_id[parent]),
         {:ok, parsed} <- ClassFile.parse(bytes, addresses: calls) do
      by_signature = Map.new(methods, &{Java.signature(&1), &1})

      for %{addresses: [_ | _]} = m <- parsed.methods,
          method = by_signature[m.name <> m.descriptor],
          into: %{},
          do: {method.id, followed(code, method, m).addresses}
    else
      _ -> %{}
    end
  end

  @doc """
  The class of the entity that a call site asks for: the last class
  constant of its statement, else what the callers give (`classes/4`).
  """
  @spec entity_classes(context(), SdmapSdk.Element.t(), map(), ClassFile.call_site()) ::
          [{SdmapSdk.Element.t(), Texts.place(), String.t()}]
  def entity_classes(context, method, m, %{classes: classes} = site) do
    case List.last(classes) do
      nil -> classes(context, method, m, site)
      class -> [{method, Java.call_place(method, site), class}]
    end
  end

  @doc """
  The classes that a call site of `method`, parsed as `m` with that call in
  its `followed/3` addresses, gets as its `Class` parameter from the callers
  of `method`, each with the method that names the class and the place there.

      <T> T load(Class<T> type) { return em.find(type, 1L); }
      Order order() { return load(Order.class); }
  """
  @spec classes(context(), SdmapSdk.Element.t(), map(), map()) ::
          [{SdmapSdk.Element.t(), Texts.place(), String.t()}]
  def classes(context, method, m, %{call: {_, _, descriptor} = call} = site) do
    with {:ok, {types, _}} <- Descriptor.method(descriptor),
         index when index != nil <- Enum.find_index(types, &(&1 == "java.lang.Class")),
         %{arguments: arguments} <-
           Enum.find(m.addresses, &(&1.call == call and &1.occurrence == site.occurrence)),
         [_ | _] = value <- Enum.at(arguments, index) do
      read = fn
        _kind, [{:class, class}] -> [class]
        _kind, _value -> []
      end

      for {_kind, place, at, class} <-
            placed(context, [{:class, {method, Java.call_place(method, site), value}}], read),
          do: {place, at, class}
    else
      _ -> []
    end
  end

  @doc "The texts that a value of `method` stands for, see `SdmapJavaFlow.Texts.trace/3`."
  @spec trace(context(), SdmapSdk.Element.t(), SdmapJavaArchive.TextFlow.value()) ::
          [SdmapJavaArchive.Addresses.value()]
  def trace(context, method, value), do: Texts.trace(context.texts, method, value)

  @doc "What the texts of calls say, by the method that decides them, see `SdmapJavaFlow.Texts.placed/3`."
  @spec placed(
          context(),
          [
            {kind,
             {SdmapSdk.Element.t(), SdmapSdk.Link.place(), SdmapJavaArchive.TextFlow.value()}}
          ],
          (kind, SdmapJavaArchive.Addresses.value() -> [fact])
        ) :: [{kind, SdmapSdk.Element.t(), Texts.place(), fact}]
        when kind: term(), fact: term()
  def placed(context, calls, read), do: Texts.placed(context.texts, calls, read)

  @doc """
  The objects of the classes that count (`known?`) which a call or method
  reference in `method` is given, each at the method that decides it, and
  whether these are all, see `SdmapJavaFlow.objects/5`.
  """
  @spec objects(
          context(),
          SdmapSdk.Element.t(),
          ClassFile.argument(),
          (String.t() -> as_boolean(term()))
        ) :: {[SdmapJavaFlow.site()], boolean()}
  def objects(context, method, argument, known?) do
    node = Java.call_node(method, argument)
    SdmapJavaFlow.objects(flow(context), method, node, argument.type, known?)
  end

  # Made where the first call asks for it, once per context and process:
  # most artifacts have none.
  defp flow(%{texts: %{cache: ref}} = context) do
    key = {__MODULE__, :flow, ref}

    with nil <- Process.get(key) do
      flow = SdmapJavaFlow.context(context.java, context.callers)
      Process.put(key, flow)
      flow
    end
  end

  @doc """
  What a field or property of the artifact's classes stands for, or nil
  if it is not known.
  """
  @spec field_text(
          %{:java => Java.t(), :read => read(), optional(atom()) => term()},
          SdmapJavaArchive.Addresses.member()
        ) :: String.t() | nil
  def field_text(%{texts: texts} = context, member),
    do: Texts.once(texts, {:field_text, member}, fn -> known_text(context, member) end)

  def field_text(context, member), do: known_text(context, member)

  @doc """
  The text that `method` gives a call as `value`, or nil if a part of it is not
  known. A parameter with `@Value` is its expression.
  """
  @spec text(
          %{:java => Java.t(), :read => read(), optional(atom()) => term()},
          SdmapSdk.Element.t(),
          SdmapJavaArchive.Addresses.value()
        ) :: String.t() | nil
  def text(context, method, value) do
    Enum.reduce_while(value, "", fn part, acc ->
      case part_text(context, method, part) do
        nil -> {:halt, nil}
        text -> {:cont, acc <> text}
      end
    end)
  end

  defp part_text(_context, _method, {:text, text}), do: text

  defp part_text(context, _method, {kind, member}) when kind in [:field, :property],
    do: field_text(context, member)

  defp part_text(context, method, {:parameter, index}),
    do:
      value_of(
        context.java,
        Enum.at(method.attributes["parameter_annotations"] || [], index) || []
      )

  defp part_text(_context, _method, _unknown), do: nil

  defp known_text(context, {owner, name, _descriptor}) do
    with %{} = class <- context.java.classes[owner] do
      field_value(context.java, class, name) || parameter_value(context, class, name) ||
        property_value(context.java, class, name)
    end
  end

  defp field_value(java, class, name) do
    Enum.find_value(Map.get(class.attributes, "fields", []), fn f ->
      if f["name"] == name, do: value_of(java, f["annotations"] || [])
    end)
  end

  defp parameter_value(context, class, name) do
    with {:ok, bytes} <- context.read.(class),
         {:ok, parsed} <- ClassFile.parse(bytes, copies: true) do
      methods = Map.new(Java.methods(context.java, class), &{&1.key, &1})
      Enum.find_value(parsed.methods, &constructor_value(context.java, class, methods, &1, name))
    else
      _ -> nil
    end
  end

  # The `@Value` on the parameter of a constructor that is stored in the
  # field `name`.
  defp constructor_value(java, class, methods, m, name) do
    with true <- m.name == "<init>",
         {index, ^name} <- List.keyfind(m.parameter_fields, name, 1),
         %{} = element <- methods["#{class.key}##{m.name}#{m.descriptor}"],
         annotations when is_list(annotations) <-
           Enum.at(Map.get(element.attributes, "parameter_annotations", []), index) do
      value_of(java, annotations)
    else
      _ -> nil
    end
  end

  defp value_of(java, annotations) do
    case Java.find(java, annotations, @value) do
      [a | _] ->
        with text when text != nil <- Java.string(a, "value"),
             do: SdmapSpringConfig.expression(text)

      [] ->
        nil
    end
  end

  # The key that a @ConfigurationProperties class binds to its field.
  defp property_value(java, class, name) do
    with prefix when is_binary(prefix) <- Beans.properties_prefix(java, class),
         true <- SdmapSpringConfig.property_key(prefix, name) in Beans.bound_keys(class, prefix) do
      "${" <> SdmapSpringConfig.property_key(prefix, name) <> "}"
    else
      _ -> nil
    end
  end
end
