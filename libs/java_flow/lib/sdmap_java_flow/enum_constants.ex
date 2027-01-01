# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.EnumConstants do
  @moduledoc """
  What the constants of an enum are created with, and so what their fields hold:

      enum Status {
        PAID(2, "paid");
        Status(int code, String text) { this.code = code; this.text = text; }
      }

  `created/3` gives `PAID` its constructor with `2` and `"paid"`, `given/5` follows
  these to the field, through the constructors that call each other, and
  `constructed?/3` says whether nothing else writes the field, so that this is its value
  for good. `flow` gives what a method does with texts (`t:SdmapJavaArchive.TextFlow.t/0`),
  or nil. Each answer reads the methods of one class; who asks often keeps it.

  `with_held/1` writes down what the constants hold for good, for whoever has the map.
  """

  alias SdmapJavaArchive.{Addresses, TextFlow}
  alias SdmapJavaFlow.Classes
  alias SdmapSdk.Element

  @typedoc """
  What a method does with texts or other values, or nil if that is not known: of
  `t:SdmapJavaArchive.TextFlow.t/0`, the values it writes to fields, and its calls.
  """
  @type flow :: (Element.t() ->
                   %{
                     :writes => [{field(), value()}],
                     :calls => [map()],
                     optional(atom()) => term()
                   }
                   | nil)

  @typedoc "A field as class, name and descriptor, if that is known."
  @type field :: {String.t(), String.t(), String.t() | nil}

  @typedoc "A value as in `SdmapJavaArchive.TextFlow`, with `{:value, value}` for one of the map."
  @type value :: [TextFlow.part() | {:value, map()} | :unknown] | nil

  @doc """
  The classes whose objects may be constants of an enum: the enums, the classes of
  their constants, and what they extend and implement.
  """
  @spec classes(Classes.t()) :: MapSet.t(String.t())
  def classes(java) do
    for {_, type} <- java.types,
        chain = Classes.hierarchy(java, type),
        Enum.any?(chain, &(&1.attributes["super"] == "java.lang.Enum")),
        t <- chain,
        into: MapSet.new(),
        do: t.key
  end

  @doc "The constants of the class, each with its constructor and what that is given."
  @spec created(Classes.t(), String.t(), flow()) :: %{
          field() => {Addresses.member(), [value()]}
        }
  def created(java, class, flow) do
    for method <- Classes.methods(java, java.types[class]),
        Classes.method_name(method) == "<clinit>",
        %{writes: writes} <- [flow.(method)],
        {member, [{:new, constructor, arguments}]} <- writes,
        into: %{},
        do: {member, {constructor, arguments}}
  end

  @doc "Whether only constructors write the field."
  @spec constructed?(Classes.t(), field(), flow()) :: boolean()
  def constructed?(java, {class, _, _} = member, flow) do
    Enum.all?(Classes.methods(java, java.types[class]), fn method ->
      does = flow.(method)

      Classes.method_name(method) == "<init>" or does == nil or
        not Enum.any?(does.writes, &match?({^member, _}, &1))
    end)
  end

  @doc "What the constructor stores in the field, or the one that it calls."
  @spec given(
          Classes.t(),
          Addresses.member(),
          [value()],
          field(),
          flow()
        ) :: [value()]
  def given(java, constructor, arguments, member, flow),
    do: given(java, constructor, arguments, member, flow, [])

  defp given(java, {class, "<init>", descriptor} = constructor, arguments, member, flow, seen) do
    with false <- constructor in seen,
         %Element{} = method <- Classes.method(java, "#{class}#<init>#{descriptor}"),
         %{} = does <- flow.(method) do
      own = for {^member, value} <- does.writes, do: TextFlow.substitute(value, arguments)

      seen = [constructor | seen]
      if own == [], do: given_on(java, does, arguments, member, flow, seen), else: own
    else
      _ -> []
    end
  end

  @doc """
  The elements, with what each constant of an enum `holds`: its name (`name()`), and the
  number, text or constant in each final field, also by the method that returns it
  (`getCode()`), if no constant has a method of its own.
  """
  @spec with_held([Element.t()]) :: [Element.t()]
  def with_held(elements) do
    enums =
      for %{type: "unit", attributes: %{"kind" => "enum"}} = e <- elements,
          into: %{},
          do: {e.id, e}

    methods =
      for %{type: "function", parent: id} = e when is_map_key(enums, id) <- elements, do: e

    methods = Enum.group_by(methods, & &1.parent)

    Enum.map(elements, fn
      %{id: id} = e when is_map_key(enums, id) -> with_held(e, Map.get(methods, id, []))
      e -> e
    end)
  end

  defp with_held(%{key: class, attributes: attributes} = enum, methods) do
    java = Classes.index([enum], methods)
    created = created(java, class, &stores/1)

    final =
      for %{"name" => name, "access" => a} <- attributes["fields"],
          "final" in a,
          "static" not in a,
          do: name

    own? = Enum.any?(created, fn {_, {{of, _, _}, _}} -> of != class end)
    getters = if own?, do: [], else: getters(methods, final)

    holds = fn name ->
      held = held(java, created[{class, name, nil}], class, final)
      by_getter = for {getter, field} <- getters, value = held[field], do: {getter, value}
      Enum.into([{"name()", %{"constant" => inspect(name)}} | by_getter], held)
    end

    fields =
      for %{"name" => name, "access" => access} = field <- attributes["fields"],
          do: if("enum" in access, do: Map.put(field, "holds", holds.(name)), else: field)

    %{enum | attributes: %{attributes | "fields" => fields}}
  end

  # A constant with a class of its own has the constructor of that.
  defp held(java, {{class, _, _} = constructor, arguments}, class, final) do
    for name <- final,
        [[{:value, value}]] <- [
          given(java, constructor, arguments, {class, name, nil}, &stores/1)
        ],
        into: %{},
        do: {name, value}
  end

  defp held(_java, _created, _class, _final), do: %{}

  defp getters(methods, final) do
    for %{attributes: %{"property" => %{"access" => "read", "name" => field}}} = m <- methods,
        field in final,
        do: {Classes.method_name(m) <> "()", field}
  end

  # What the code of a constructor stores and calls, and which constants the class creates,
  # each by its name, which the compiler hands over first: of numbers too.
  defp stores(%{attributes: %{"control_flow" => %{"nodes" => nodes}}}) do
    same = for {%{"same_as" => value}, i} <- Enum.with_index(nodes), into: %{}, do: {i, value}
    given = fn node -> Enum.map(node["from"] || [], &part(&1, same)) end

    writes =
      for node <- nodes, write = store(node, same, given), do: write

    calls =
      for %{"kind" => "call", "constructor" => true, "method" => key} = node <- nodes,
          do: %{call: member(key), on: :this, arguments: given.(node)}

    %{writes: writes, calls: calls}
  end

  defp stores(_method), do: nil

  defp store(%{"kind" => "write", "of" => %{"this" => true}} = node, same, _given),
    do: {{node["class"], node["field"], nil}, part(node["value"], same)}

  # An array, such as `new String[] {"a"}`, has no constructor.
  defp store(
         %{
           "kind" => "create",
           "method" => method,
           "from" => [%{"constant" => <<?", text::binary>>} | _]
         } = node,
         _same,
         given
       ) do
    {class, _, _} = constructor = member(method)
    of = String.replace(class, ~r/\$\d+$/, "")
    {{of, String.trim_trailing(text, "\""), nil}, [{:new, constructor, given.(node)}]}
  end

  defp store(_node, _same, _given), do: nil

  # A number is the same in an object, such as `Integer.valueOf(2)`.
  defp part(%{"node" => i}, same) when is_map_key(same, i), do: part(same[i], same)
  defp part(%{"parameter" => i}, _same), do: [{:parameter, i}]
  defp part(%{"constant" => text} = value, _same) when text != "…", do: [{:value, value}]
  defp part(%{"static" => _} = value, _same), do: [{:value, value}]
  defp part(_value, _same), do: [:unknown]

  defp member(key) do
    [class, method] = String.split(key, "#", parts: 2)
    [name, rest] = String.split(method, "(", parts: 2)
    {class, name, "(" <> rest}
  end

  defp given_on(java, does, arguments, member, flow, seen) do
    for %{call: {_, "<init>", _} = next, on: :this} = call <- does.calls,
        passed = Enum.map(call.arguments, &TextFlow.substitute(&1, arguments)),
        value <- given(java, next, passed, member, flow, seen),
        do: value
  end
end
