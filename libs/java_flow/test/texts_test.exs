# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.TextsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import StreamData, only: [shuffle: 1]

  alias SdmapJavaArchive.{Addresses, ClassFile, Endings, Hierarchy, Zip}
  alias SdmapJavaFlow.{CallPlaces, Classes, EnumConstants, Texts}
  alias SdmapSdk.Element

  # Classes built by javac from test/fixtures/texts (build.sh).
  @jar Path.expand("fixtures/texts/texts.jar", __DIR__)
  @texts "io.sdmap.texts.Texts"
  @targets [{@texts, "send"}, {@texts, "find"}, {"java.io.PrintStream", "println"}]

  @sure "io.sdmap.texts.Sure"
  @beans %{
    {@sure, "all"} => {[@sure <> "$Printer", @sure <> "$Twice"], true},
    {@sure, "some"} => {[@sure <> "$Printer", @sure <> "$Silent"], true}
  }

  setup_all do
    bytes = File.read!(@jar)
    {:ok, entries, []} = Zip.entries(bytes)

    classes =
      for %{name: name} = entry <- entries, String.ends_with?(name, ".class") do
        {:ok, class} = Zip.read(bytes, entry)
        {:ok, parsed} = ClassFile.parse(class, control_flow: true, addresses: @targets)
        {class, parsed}
      end

    {bytes, parsed} = Enum.unzip(classes)
    %{classes: Enum.zip(bytes, ended(parsed))}
  end

  # The classes with the calls that never run, as the `jar` analyzer gives
  # them.
  defp ended(classes) do
    hierarchy = Hierarchy.new(classes)
    refs = for c <- classes, m <- c.methods, {ref, _kind} <- m.invocations, uniq: true, do: ref

    Endings.apply(
      classes,
      Map.new(refs, &{&1, Hierarchy.resolve(hierarchy, &1)}),
      hierarchy,
      Hierarchy.overrides(hierarchy)
    )
  end

  defp key({class, name, descriptor}), do: "#{class}##{name}#{descriptor}"

  # A method that a class inherits belongs to its super class.
  defp called(ids, supers, {class, name, descriptor}) do
    ids[key({class, name, descriptor})] ||
      (supers[class] && called(ids, supers, {supers[class], name, descriptor}))
  end

  # The expression of a setting that a method gives back.
  defp configured({_, "configured", _}), do: "${configured}"
  defp configured(_other), do: nil

  # The elements and calls of the classes, as the `jar` analyzer gives them.
  defp context(classes, order \\ & &1) do
    units =
      for {bytes, c} <- classes do
        fields = for f <- c.fields, do: %{"name" => f.name, "access" => f.access}

        attributes = %{
          "super" => c.super,
          "interfaces" => c.interfaces,
          "fields" => fields,
          "kind" => c.kind,
          "access" => c.access
        }

        {bytes, c, Element.new("unit", "app", c.name, attributes: attributes)}
      end

    methods =
      for {_, c, unit} <- units, m <- c.methods do
        attributes = %{"control_flow" => dispatched(m.control_flow), "access" => m.access}

        {m,
         Element.new("function", "app", key({c.name, m.name, m.descriptor}),
           parent: unit.id,
           attributes: attributes
         )}
      end

    ids = Map.new(methods, fn {_, e} -> {e.key, e.id} end)

    supers = Map.new(classes, fn {_, c} -> {c.name, c.super} end)

    callers =
      for(
        {m, e} <- order.(methods),
        call <- m.calls,
        id = called(ids, supers, call),
        do: {id, e.id}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    code = Map.new(units, fn {bytes, _, unit} -> {unit.id, bytes} end)
    elements = for({_, _, unit} <- units, do: unit) ++ for {_, e} <- methods, do: e
    functions = order.(for {_, e} <- methods, do: e)

    ctx =
      Texts.context(
        Classes.index(for({_, _, unit} <- units, do: unit), functions),
        Map.new(elements, &{&1.id, &1}),
        callers,
        &Map.fetch(code, &1.id),
        &configured/1,
        @beans
      )

    {ctx, methods}
  end

  # The calls that may run an overriding method, as the `jar` analyzer marks
  # them.
  defp dispatched(%{"nodes" => nodes} = flow) do
    nodes =
      for n <- nodes do
        if String.contains?(n["method"] || "", ["$Port#", "$Template#step"]),
          do: Map.put(n, "dispatch", true),
          else: n
      end

    %{flow | "nodes" => nodes}
  end

  defp dispatched(nil), do: nil

  # What the calls of `send` in the methods with that name pass.
  defp sent({ctx, methods}, name) do
    for {m, element} <- methods,
        String.contains?(element.key, "##{name}("),
        site <- Texts.sites(ctx, element, m),
        text <- Texts.trace(ctx, element, hd(site.arguments)),
        do: Addresses.render(text, fn {_, name, _} -> "${#{name}}" end)
  end

  test "each way of plain Java to pass a text", %{classes: classes} do
    code = context(classes)

    for {name, texts} <- [
          {"direct", ["direct"]},
          {"help", ["helper"]},
          {"branch", ["branch a!", "branch b!"]},
          {"optional", ["select", "select order", "select where", "select where order"]},
          {"early", ["late"]},
          {"switched", ["many", "one", "two"]},
          {"caught", ["caught", "tried"]},
          {"returned", ["made returned"]},
          {"field", ["held"]},
          {"configured", ["${configured}"]},
          {"inherited", ["host/x"]},
          {"sendFromBase", ["base inherited"]},
          {"loop", ["loop-a", "loop-b"]},
          {"array", ["array-a", "array-b"]},
          {"lambda$each$2", ["lambda each-c"]},
          {"collected", ["added-a", "added-b"]},
          {"sendAll", ["listed-a", "listed-b"]},
          {"sendSupplied", ["supplied"]},
          {"go", ["port"]},
          {"dispatched", ["port name"]},
          {"unknown", ["unknown {}", "{}"]}
        ],
        do: assert({name, sent(code, name)} == {name, texts})
  end

  test "a constant of an enum has what it is created with", %{classes: classes} do
    code = context(classes)

    for {name, texts} <- [
          {"Field", ["first"]},
          {"Method", ["first"]},
          {"Built", ["a first"]},
          {"Local", ["second"]},
          {"Chosen", ["first"]},
          {"OwnBody", ["body of FIRST"]},
          {"Delegated", ["to second"]},
          {"BehindInterface", ["first"]},
          {"Computed", ["{}"]},
          # Which constant it is, the code leaves open.
          {"Either", ["first", "second"]},
          {"Open", ["first", "second"]},
          {"Changing", ["first", "second"]},
          {"All", ["first", "second"]}
        ],
        do: assert({name, sent(code, "enum" <> name)} == {name, texts})
  end

  test "the constants of an enum, and what their constructors store", %{classes: classes} do
    {%{java: java}, _methods} = context(classes)
    enums = EnumConstants.classes(java)

    [text, delegating, named] =
      for n <- ~w(Text Delegating Named), do: "io.sdmap.texts.Enums$#{n}"

    assert text in enums and named in enums and @texts not in enums

    flows =
      for {bytes, _} <- classes,
          {:ok, c} =
            ClassFile.parse(bytes, text_flow: {&(&1 in enums), fn _, _ -> nil end}),
          m <- c.methods,
          into: %{},
          do: {key({c.name, m.name, m.descriptor}), m.text_flow}

    flow = &flows[&1.key]

    held = fn class ->
      field = {class, "value", "Ljava/lang/String;"}

      for {{_, constant, _}, {constructor, arguments}} <-
            Enum.sort(EnumConstants.created(java, class, flow)),
          do: {constant, EnumConstants.given(java, constructor, arguments, field, flow)}
    end

    assert held.(text) == [{"FIRST", [[text: "first"]]}, {"SECOND", [[text: "second"]]}]

    assert held.(delegating) == [
             {"FIRST", [[text: "to first"]]},
             {"SECOND", [[text: "to second"]]}
           ]

    assert EnumConstants.constructed?(java, {text, "value", "Ljava/lang/String;"}, flow)
  end

  test "an enum keeps an array of texts" do
    enum = %Element{
      id: "u",
      type: "unit",
      key: "a.Mode",
      name: "Mode",
      source: "s",
      attributes: %{
        "kind" => "enum",
        "fields" => [
          %{"name" => "ON", "access" => ["enum", "final", "static"]},
          %{"name" => "names", "access" => ["final", "private"]}
        ]
      }
    }

    constructor = "a.Mode#<init>(Ljava/lang/String;I)V"

    flow = fn key, nodes ->
      %{enum | id: key, type: "function", key: key, parent: "u"}
      |> Map.put(:attributes, %{"control_flow" => %{"nodes" => nodes}})
    end

    made = [
      # `new String[] {"on", "yes"}`
      %{"kind" => "create", "from" => [%{"constant" => "\"on\""}, %{"constant" => "\"yes\""}]}
    ]

    creates = %{
      "kind" => "create",
      "class" => "a.Mode",
      "method" => constructor,
      "from" => [%{"constant" => "\"ON\""}, %{"constant" => "0"}]
    }

    methods = [flow.(constructor, made), flow.("a.Mode#<clinit>()V", [creates])]
    [%{attributes: %{"fields" => [on, _names]}} | _] = EnumConstants.with_held([enum | methods])
    assert on["holds"] == %{"name()" => %{"constant" => "\"ON\""}}
  end

  test "a constant that callers pass counts at each of them", %{classes: classes} do
    printed =
      for {name, text, _} <- printed(context(classes)),
          "enumPass" <> _ = name <- [name],
          do: {name, text}

    assert Enum.sort(printed) == [
             {"enumPassFirst", "passed first"},
             {"enumPassSecond", "passed second"}
           ]
  end

  # What the texts of calls of one kind say.
  defp placed(ctx, calls, read) do
    for {:call, place, at, fact} <-
          Texts.placed(ctx, for(call <- calls, do: {:call, call}), fn :call, text ->
            read.(text)
          end),
        do: {place, at, fact}
  end

  # The texts that `send` prints, each with the method that decides it.
  defp printed({ctx, methods}, line \\ 1, method \\ "#{@texts}#send(") do
    [{m, send}] = for {_, e} = found <- methods, e.key =~ method, do: found
    [%{arguments: [value]}] = Texts.sites(ctx, send, m)
    render = &[Addresses.render(&1, fn {_, name, _} -> "${#{name}}" end)]

    for {place, at, text} <- placed(ctx, [{send, {line, nil}, value}], render) do
      {place.key |> String.split(["#", "("]) |> Enum.at(1), text, elem(at, 0)}
    end
  end

  defp deep(code) do
    code
    |> printed(1, "io.sdmap.texts.Deep#print(")
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  test "a call that never runs has no text", %{classes: classes} do
    {ctx, methods} = code = context(classes)
    texts = for {_, text, _} <- printed(code), do: text
    assert "caught it" in texts
    refute "never runs" in texts
    # An aspect around stop() may catch what it throws.
    assert "behind a throw" in texts

    [{m, print}] = for {_, e} = found <- methods, e.key =~ "#otherCatchPrint(", do: found
    assert [_, _] = m.addresses
    assert [%{occurrence: 1}] = Texts.sites(ctx, print, m)
  end

  test "a text belongs to the method that decides it, at its call", %{classes: classes} do
    printed = printed(context(classes))
    places = for {name, text, _} <- printed, do: {name, text}

    for place <- [
          {"direct", "direct"},
          {"helper", "helper"},
          {"branch", "branch a!"},
          {"branch", "branch b!"},
          {"listed", "listed-a"},
          {"dispatched", "port"},
          {"dispatched", "port name"},
          {"lambda$captured$0", "captured"},
          {"inherited", "host/x"},
          {"unknown", "unknown {}"}
        ],
        do: assert(place in places)

    refute Enum.any?(places, fn {name, _} -> name in ~w(help sendAll go) end)
    assert Enum.count(places, &match?({_, "helper"}, &1)) == 1
    lines = for {_, _, line} <- printed, do: line
    assert Enum.all?(lines, &(is_integer(&1) and &1 > 0))
  end

  test "what no caller decides stays with the call", %{classes: classes} do
    {ctx, methods} = context(classes)
    assert {"send", "{}", 7} in printed({ctx, methods}, 7)
    assert printed({%{ctx | callers: %{}, cache: make_ref()}, methods}, 7) == [{"send", "{}", 7}]
  end

  test "a lambda has what it captures", %{classes: classes} do
    code = context(classes)
    lambdas = for n <- 0..1, name <- ~w(captured inLambda), do: sent(code, "lambda$#{name}$#{n}")

    assert Enum.sort(Enum.concat(lambdas)) == ["captured", "in lambda captured by caller"]
  end

  test "a method reference has the elements it is handed", %{classes: classes} do
    texts = sent(context(classes), "send")
    assert "each-a" in texts and "each-b" in texts
  end

  test "a reference to a library method is a call with each element", %{classes: classes} do
    {ctx, methods} = context(classes)
    [{m, element}] = for {_, e} = found <- methods, e.key =~ "#referred(", do: found

    assert m.addresses == []
    assert [%{call: {_, "println", _}, occurrence: 0} = site] = Texts.sites(ctx, element, m)
    assert site.lambda

    assert Texts.trace(ctx, element, hd(site.arguments)) == [
             [{:text, "printed-a"}],
             [{:text, "printed-b"}]
           ]
  end

  test "a class constant comes through parameters, not from a method", %{classes: classes} do
    {ctx, methods} = context(classes)

    found =
      for {m, element} <- methods,
          %{call: {_, "find", _}, arguments: [value]} <- Texts.sites(ctx, element, m),
          [_, name] = Regex.run(~r/#(\w+)\(/, element.key),
          into: %{},
          do: {name, Texts.trace(ctx, element, value)}

    assert %{"typed" => [[{:class, @texts}]]} = found
    assert found["findAll"] == [[{:class, "io.sdmap.texts.Base"}]]
    assert [[part]] = found["ownType"]
    refute match?({:class, _}, part)
  end

  test "a method that calls itself comes to an end", %{classes: classes} do
    assert Enum.all?(sent(context(classes), "recursive"), &(&1 =~ ~r/\A(x+|\{\})\z/))
  end

  test "texts come from however far, with the arguments of a call together", %{classes: classes} do
    texts = deep(context(classes))

    assert texts["deep"] == ["deep"]
    assert texts["first"] == ["a/1"]
    assert texts["second"] == ["b/2"]
  end

  test "what comes around a circle of calls is unknown", %{classes: classes} do
    texts = deep(context(classes))

    assert texts["startAgain"] == ["again start"]
    assert texts["again"] == ["again {}x"]
    assert texts["startPing"] == ["ping start"]
    assert texts["ping"] == ["ping oi{}"]
    assert texts["result"] == ["end", "y{}"]
  end

  test "a call that more than four methods may answer says nothing", %{classes: classes} do
    assert deep(context(classes))["anyOf"] == ["any ${text}"]
  end

  test "a field has what is stored in it for objects of the type", %{classes: classes} do
    texts =
      classes
      |> context()
      |> printed(1, "io.sdmap.texts.Typed#print(")
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    assert texts["declared"] == ["any", "host", "localhost"]
    assert texts["general"] == ["any", "host", "localhost", "page", "tested"]
    assert texts["tested"] == ["any", "page", "tested"]
    assert texts["testedNot"] == texts["declared"]
    # What is known of `host` says nothing of the box that it reads.
    assert texts["ofOther"] == texts["general"]
  end

  test "a field that a database fills may hold more than what the code stores", context do
    {ctx, methods} = context(context.classes)
    entity = %{"annotations" => [%{"type" => "jakarta.persistence.MappedSuperclass"}]}

    types =
      Map.update!(ctx.java.types, "io.sdmap.texts.Typed$BoxBase", fn type ->
        %{type | attributes: Map.merge(type.attributes, entity)}
      end)

    ctx = %{ctx | java: %{ctx.java | types: types}}

    texts =
      for {"declared", text, _line} <-
            printed({ctx, methods}, 1, "io.sdmap.texts.Typed#print("),
          do: text

    assert texts == ["${name}"]
  end

  test "without the class files nothing is followed", %{classes: classes} do
    {ctx, methods} = context(classes)
    code = {%{ctx | read: fn _ -> :error end}, methods}
    assert sent(code, "direct") == ["direct"]
    assert sent(code, "help") == ["{}"]
  end

  # The texts of `send` by the method that decides them, each with the
  # numbers of the texts it is one of and how many there are.
  defp chosen(classes) do
    {ctx, methods} = context(classes)
    [{m, send}] = for {_, e} = found <- methods, e.key =~ "#{@texts}#send(", do: found
    [%{arguments: [value]}] = Texts.sites(ctx, send, m)
    render = &[Addresses.render(&1, fn {_, name, _} -> "${#{name}}" end)]

    for {place, at, text} <- placed(ctx, [{send, {1, 0}, value}], render) do
      # Whether the call may not come at all is not asked here.
      choice =
        case at do
          {_line, _node, {_name, texts, of}} -> {texts, of}
          {_line, _node, :possible} -> :possible
          _ -> :always
        end

      {place.key |> String.split(["#", "("]) |> Enum.at(1), {text, choice}}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  test "of the texts of one call only one holds each time", %{classes: classes} do
    chosen = chosen(classes)

    assert chosen["branch"] == [{"branch a!", {[0], 2}}, {"branch b!", {[1], 2}}]
    assert {_, {[_], 3}} = hd(chosen["switched"])
    assert chosen["switched"] |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() == 3
    assert chosen["direct"] == [{"direct", :always}]

    # A loop takes every element.
    for name <- ~w(loop array listed collected), {_text, choice} <- chosen[name] do
      assert choice == :always, name
    end
  end

  test "a place is the call that decides the text, by its line and its node", context do
    {ctx, methods} = code = context(context.classes)
    [{m, send}] = for {_, e} = found <- methods, e.key =~ "#{@texts}#send(", do: found
    [%{arguments: [value]}] = Texts.sites(ctx, send, m)
    places = placed(ctx, [{send, {1, 0}, value}], &[&1])
    assert length(places) >= length(printed(code))

    for {%{id: id} = place, at, _text} <- places, id != send.id do
      {line, node} = {elem(at, 0), elem(at, 1)}

      assert %{"kind" => "call", "line" => ^line} =
               Enum.at(place.attributes["control_flow"]["nodes"], node)
    end
  end

  # The texts that the methods of `Sure` hand on to `println`, by the method
  # that decides them, and whether it surely prints them.
  defp surely(context, order \\ & &1),
    do:
      for(
        {name, at, text} <- handed_on(context, "Sure", order),
        do: {name, text, not match?({_, _, :unsure}, at)}
      )

  defp handed_on({ctx, methods}, class, order \\ & &1) do
    start = "io.sdmap.texts.#{class}"

    calls =
      for {m, element} <- methods,
          String.starts_with?(element.key, start),
          %{call: {_, "println", _} = call, arguments: [value]} = site <-
            Texts.sites(ctx, element, m),
          place = CallPlaces.place(CallPlaces.read(element), Map.put(site, :call, call)),
          do: {element, place, value}

    for {place, at, [{:text, text}]} <- placed(ctx, order.(calls), &[&1]),
        do: {place.key |> String.split(["#", "("]) |> Enum.at(1), at, text}
  end

  test "a place that hands a text on surely makes the call if every way does", context do
    surely = surely(context(context.classes))
    assert Enum.all?(surely, fn {name, text, _} -> name == text end)

    assert Enum.sort(for {_, text, true} <- surely, do: text) ==
             ~w(allBeans branches created own ownClass plain start thrown)

    assert Enum.sort(for {_, text, false} <- surely, do: text) ==
             ~w(again caught condition deepAbove deepBelow early inLambda) ++
               ~w(someBeans unknownField unknownObject)
  end

  test "calls of several kinds are sure together if they say the same", context do
    {ctx, methods} = context(context.classes)

    calls =
      for {m, element} <- methods,
          name <- ~w(print printAgain ifOn),
          String.contains?(element.key, "Sure##{name}("),
          %{call: {_, "println", _}} = site <- Texts.sites(ctx, element, m),
          place = CallPlaces.place(CallPlaces.read(element), site),
          do: {name, {element, place, hd(site.arguments)}}

    unsure = fn read ->
      for {_kind, place, {_, _, :unsure}, _} <- Texts.placed(ctx, calls, read),
          uniq: true,
          do: place.key |> String.split(["#", "("]) |> Enum.at(1)
    end

    together = unsure.(fn _kind, text -> [text] end)
    refute "branches" in together
    assert "condition" in together
    assert "branches" in unsure.(fn kind, text -> [{kind, text}] end)
  end

  test "one of two texts is a choice only where the call surely takes it", context do
    assert [
             {"perhaps", {_, node, :possible}, "first"},
             {"perhaps", {_, node, :possible}, "second"},
             {"printed", {_, other, {name, [0], 2}}, "first"},
             {"printed", {_, other, {name, [1], 2}}, "second"}
           ] = Enum.sort(handed_on(context(context.classes), "Chosen"))
  end

  property "the order of the methods and callers does not matter", %{classes: classes} do
    names = ~w(help sendAll collected field dispatched go)
    expected = for name <- names, do: sent(context(classes), name)
    places = printed(context(classes))
    deep = deep(context(classes))
    surely = surely(context(classes))

    check all(seed <- shuffle(Enum.to_list(1..50)), max_runs: 10) do
      order = fn list ->
        list
        |> Enum.zip(Stream.cycle(seed))
        |> Enum.sort_by(&elem(&1, 1))
        |> Enum.map(&elem(&1, 0))
      end

      assert for(name <- names, do: sent(context(classes, order), name)) == expected
      assert printed(context(classes, order)) == places
      assert deep(context(classes, order)) == deep
      assert surely(context(classes, order), order) == surely
    end
  end

  test "a place at a method reference that may not run, or at the call that gets it" do
    each = "java.util.List#forEach(Ljava/util/function/Consumer;)V"
    execute = %{"kind" => "call", "lambda" => true, "method" => "db.Jdbc#execute()V"}
    loop = %{"kind" => "call", "method" => each, "from" => [%{"node" => 0}]}

    run = fn on, node ->
      flow = %{"nodes" => [execute, Map.put(loop, "on", on), on], "edges" => []}
      method = Element.new("function", "app", "a.B#c()V", attributes: %{"control_flow" => flow})
      Texts.put_places(%{}, [{3, node}], method)["runs"]
    end

    for node <- [0, 1], do: assert(run.(%{"parameter" => 0}, node) == "possible")
    assert run.(%{"parameter" => 0}, 2) == nil
  end

  test "processes read the code of each class once between them", %{classes: classes} do
    {ctx, methods} = context(classes)
    reads = :counters.new(1, [])

    read = fn class ->
      :counters.add(reads, 1, 1)
      ctx.read.(class)
    end

    sites = fn ctx -> for {m, element} <- methods, do: Texts.sites(ctx, element, m) end
    expected = sites.(%{ctx | read: read, cache: make_ref()})
    once = :counters.get(reads, 1)

    Texts.shared(%{ctx | read: read}, fn ctx ->
      found = 1..8 |> Task.async_stream(fn _ -> sites.(ctx) end) |> Enum.map(&elem(&1, 1))
      assert Enum.uniq(found) == [expected]
    end)

    assert :counters.get(reads, 1) == 2 * once
  end

  test "the next one reads the code that another failed to read", %{classes: classes} do
    {ctx, methods} = context(classes)
    sites = fn ctx -> for {m, element} <- methods, do: Texts.sites(ctx, element, m) end

    Texts.shared(ctx, fn shared ->
      assert_raise RuntimeError, fn -> sites.(%{shared | read: fn _ -> raise "no" end}) end
      assert sites.(shared) == sites.(ctx)
    end)
  end
end
