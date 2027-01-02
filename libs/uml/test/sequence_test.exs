# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.SequenceTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapUml.TestHelper

  alias SdmapSdk.{Element, Link}
  alias SdmapUml.Sequence

  @golden Path.expand("golden/sample-app.sequences.md", __DIR__)

  test "matches the golden file for the sample app" do
    {elements, links} = sample_app()

    # Markdown with Mermaid blocks, so that the diagrams can be seen on GitHub.
    header = """
    <!--
    SPDX-FileCopyrightText: 2026 financelurker
    SPDX-License-Identifier: AGPL-3.0-only
    -->

    # Sample app: sequence diagrams, 3 levels deep

    Golden file of `libs/uml/test/sequence_test.exs`.
    """

    sections =
      for d <- SdmapUml.sequences(elements, links, 3),
          do: "## #{Enum.join(d.path, " / ")}\n\n```mermaid\n#{d.text}```\n"

    actual = Enum.join([header | sections], "\n")

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "depth 1 shows the entry method's own calls only, lambda bodies inlined" do
    {elements, links} = sample_app()

    [show] =
      for d <- SdmapUml.sequences(elements, links, 1),
          d.path == ["Sequences", "GET /owners/#{"{id}"}"],
          do: d

    assert messages(show.text) == [
             "p0->>p1: show#40;id: long#41;: String",
             "p1->>p2: welcome#40;id: long#41;: String",
             "Note right of p2: goes on, not shown"
           ]

    [deeper] =
      for d <- SdmapUml.sequences(elements, links, 2), d.path == show.path, do: d

    # welcome calls findById, then, in its lambda body, Owner.name().
    assert messages(deeper.text) == [
             "p0->>p1: show#40;id: long#41;: String",
             "p1->>p2: welcome#40;id: long#41;: String",
             "p2->>p3: findById#40;id: long#41;: Optional#60;Owner#62;",
             "Note right of p3: goes on, not shown",
             "p2->>p4: name#40;#41;: String"
           ]
  end

  test "methods/7 lists the methods messaged, in order, each once" do
    {elements, links} = sample_app()
    by_id = Map.new(elements, &{&1.id, &1})

    [entry] =
      for e <- Sequence.entry_points(elements, links), e.element.name == "GET /owners/{id}", do: e

    methods = Sequence.methods(entry, 2, by_id, Sequence.calls(links))

    assert Enum.map(methods, & &1.name) == [
             "show(long)",
             "welcome(long)",
             "findById(long)",
             "name()"
           ]
  end

  # A small map: class A with entry method a, which calls b.x, then a.y,
  # then the lambda body l; l calls b.z; b.x calls back a.a.
  defp small(extra_links \\ []) do
    artifact = element("artifact", "app.jar", name: "app")
    pkg = element("namespace", "p", parent: artifact.id)
    a = element("unit", "p.A", name: "A", parent: pkg.id, attributes: %{"kind" => "class"})
    b = element("unit", "p.B", name: "B", parent: pkg.id, attributes: %{"kind" => "class"})

    m = fn class, key, name, attrs ->
      element("function", key, name: name, parent: class.id, attributes: attrs)
    end

    aa = m.(a, "p.A#a()", "a()", %{})
    ay = m.(a, "p.A#y()", "y()", %{})

    l =
      m.(a, "p.A#lambda$a$0()", "lambda$a$0()", %{"access" => ["private", "static", "synthetic"]})

    bx = m.(b, "p.B#x()", "x()", %{})
    bz = m.(b, "p.B#z()", "z()", %{})
    endpoint = element("operation", "http - GET /a", name: "GET /a", parent: artifact.id)

    links =
      [
        Link.new("exposes", aa.id, endpoint.id),
        Link.new("calls", aa.id, bx.id, %{"order" => 0}),
        Link.new("calls", aa.id, ay.id, %{"order" => 1}),
        Link.new("calls", aa.id, l.id, %{"order" => 2}),
        Link.new("calls", l.id, bz.id, %{"order" => 0}),
        Link.new("calls", bx.id, aa.id, %{"order" => 0})
      ] ++ extra_links

    {[artifact, pkg, a, b, aa, ay, l, bx, bz, endpoint], links}
  end

  test "follows order, inlines lambda bodies and marks recursion" do
    {elements, links} = small()
    [d] = SdmapUml.sequences(elements, links, 5)

    assert d.text =~ "participant p0 as GET /a\n  participant p1 as A\n  participant p2 as B\n"

    assert messages(d.text) == [
             "p0->>p1: a#40;#41;",
             "p1->>p2: x#40;#41;",
             "p2->>p1: a#40;#41;",
             "Note right of p1: recursion",
             "p1->>p1: y#40;#41;",
             "p1->>p2: z#40;#41;"
           ]
  end

  # A map where A.go() calls the interface method Api.run() (dispatch), with
  # the implementations One and Two (Two through its super class Base), and
  # Base.run() calling Two.help().
  defp dispatching(extra \\ []) do
    artifact = element("artifact", "app.jar", name: "app")
    pkg = element("namespace", "p", parent: artifact.id)

    class = fn key, name ->
      element("unit", key, name: name, parent: pkg.id, attributes: %{"kind" => "class"})
    end

    [a, api, one, base, two] =
      Enum.map(~w(A Api One Base Two), &class.("p." <> &1, &1))

    m = fn class, key, name, attrs ->
      element("function", key, name: name, parent: class.id, attributes: attrs)
    end

    go = m.(a, "p.A#go()", "go()", %{})
    run = m.(api, "p.Api#run()", "run()", %{"access" => ["public", "abstract"]})
    one_run = m.(one, "p.One#run()", "run()", %{})
    base_run = m.(base, "p.Base#run()", "run()", %{"access" => ["public", "abstract"]})
    two_run = m.(two, "p.Two#run()", "run()", %{})
    help = m.(two, "p.Two#help()", "help()", %{})
    endpoint = element("operation", "http - GET /go", name: "GET /go", parent: artifact.id)

    links =
      [
        Link.new("exposes", go.id, endpoint.id),
        Link.new("calls", go.id, run.id, %{"order" => 0, "dispatch" => true}),
        Link.new("implements", one_run.id, run.id),
        Link.new("implements", base_run.id, run.id),
        Link.new("implements", two_run.id, base_run.id),
        Link.new("calls", two_run.id, help.id, %{"order" => 0})
      ] ++ extra

    elements = [artifact, pkg, a, api, one, base, two, go, run, one_run, base_run, two_run, help]
    {elements ++ [endpoint], links}
  end

  test "a dispatched call shows one alternative per implementation with code" do
    {elements, links} = dispatching()
    [d] = SdmapUml.sequences(elements, links, 3)

    lines = d.text |> String.split("\n", trim: true) |> Enum.map(&String.trim/1)
    from = Enum.find_index(lines, &(&1 == "alt Api.run(): One"))

    assert Enum.drop(lines, from) == [
             "alt Api.run(): One",
             "p1->>p2: run#40;#41;",
             "else Two",
             "p1->>p3: run#40;#41;",
             "p3->>p3: help#40;#41;",
             "end"
           ]

    # The interface itself is no lifeline: no message goes to it.
    refute d.text =~ "as Api"
  end

  test "lifelines and alternatives of the same name are told apart by their package" do
    {elements, links} = dispatching()

    elements =
      for e <- elements do
        case e.key do
          "p.One" -> %{e | key: "p.one.Impl", name: "Impl"}
          "p.Two" -> %{e | key: "p.two.Impl", name: "Impl"}
          _ -> e
        end
      end

    [d] = SdmapUml.sequences(elements, links, 3)
    assert d.text =~ "participant p1 as A\n  participant p2 as p.one.Impl\n"
    assert d.text =~ "participant p3 as p.two.Impl\n"
    assert d.text =~ "alt Api.run(): p.one.Impl\n"
    assert d.text =~ "else p.two.Impl\n"
  end

  test "an entry that names a method of a dispatched call shows it alone" do
    {elements, links} = dispatching()
    two = Enum.find(elements, &(&1.key == "p.Two#run()"))
    call = Enum.find(links, &(&1.type == "calls" and &1.attributes["dispatch"] == true))

    links =
      for l <- links do
        if l.type == "exposes",
          do: %{l | attributes: %{"calls" => %{call.from => [two.id]}}},
          else: l
      end

    [d] = SdmapUml.sequences(elements, links, 3)
    assert d.text =~ "alt Api.run(): Two"
    refute d.text =~ "One"
  end

  test "a method that takes a message shows only what its link names" do
    function = &Element.new("function", "s", "p.#{&1}()V", name: "#{&1}()")
    [place, run, prepare, pack] = Enum.map(~w(A#place B#run B#prepare B#pack), function)
    channel = Element.new("channel", "s", "queue s q", name: "q")

    [begun, packed] =
      for n <- ~w(begun packed), do: Element.new("channel", "s", "queue s #{n}", name: n)

    entry = Element.new("operation", "s", "http s GET /a", name: "GET /a")

    links = fn attributes ->
      [
        Link.new("exposes", place.id, entry.id),
        Link.new("publishes", place.id, channel.id),
        Link.new("listens", run.id, channel.id, attributes),
        Link.new("calls", run.id, prepare.id, %{"order" => 0}),
        Link.new("calls", run.id, pack.id, %{"order" => 1}),
        Link.new("publishes", run.id, begun.id),
        Link.new("publishes", run.id, packed.id)
      ]
    end

    texts = fn attributes ->
      elements = [place, run, prepare, pack, channel, begun, packed, entry]
      sequences = SdmapUml.sequences(elements, links.(attributes), 5)
      assert length(sequences) == 2
      Enum.map(sequences, & &1.text)
    end

    for text <- texts.(%{}), name <- ~w(prepare pack# begun packed), do: assert(text =~ name)

    # The same for the diagram of the queue itself.
    for text <- texts.(%{"calls" => %{run.id => [pack.id]}, "uses" => %{run.id => [packed.id]}}) do
      for name <- ~w(pack# packed), do: assert(text =~ name)
      for name <- ~w(prepare begun), do: refute(text =~ name)
    end
  end

  test "a dispatched call with one implementation is an alt of one; without dispatch a call" do
    {elements, links} = dispatching()
    one = Enum.find(elements, &(&1.key == "p.One#run()"))
    links = Enum.reject(links, &(&1.from == one.id))
    [d] = SdmapUml.sequences(elements, links, 3)
    lines = d.text |> String.split("\n", trim: true) |> Enum.map(&String.trim/1)
    from = Enum.find_index(lines, &(&1 == "alt Api.run(): Two"))

    # More implementations may come at run time: the extension point shows.
    assert Enum.drop(lines, from) == [
             "alt Api.run(): Two",
             "p1->>p2: run#40;#41;",
             "p2->>p2: help#40;#41;",
             "end"
           ]

    plain = Enum.map(links, &if(&1.type == "calls", do: %{&1 | attributes: %{}}, else: &1))
    [d] = SdmapUml.sequences(elements, plain, 3)
    assert d.text =~ "participant p2 as Api"
    refute d.text =~ "alt "
  end

  test "a dispatched call shows only the methods that it can reach, where the map tells" do
    {elements, links} = dispatching()
    call = %{"kind" => "call", "method" => "p.Api#run()", "dispatch" => true}
    made = [%{"kind" => "create", "class" => "p.Two"}, Map.put(call, "on", %{"node" => 0})]

    alternatives = fn nodes ->
      edges = for i <- 1..(length(nodes) - 1)//1, do: %{"from" => i - 1, "to" => i}
      flow = %{"nodes" => nodes, "edges" => edges}

      elements =
        Enum.map(elements, fn
          %{key: "p.A#go()"} = e -> %{e | attributes: %{"control_flow" => flow}}
          e -> e
        end)

      [d] = SdmapUml.sequences(elements, links, 1)
      for [_, name] <- Regex.scan(~r/^  (?:alt|else) (.*)$/m, d.text), do: name
    end

    assert alternatives.(made) == ["Api.run(): Two"]
    assert alternatives.([call]) == ["Api.run(): One", "Two"]
    assert alternatives.([]) == ["Api.run(): One", "Two"]
  end

  test "an abstract method that nothing in the map implements says so" do
    {elements, links} = dispatching()
    links = Enum.reject(links, &(&1.type == "implements"))
    [d] = SdmapUml.sequences(elements, links, 3)
    lines = d.text |> String.split("\n", trim: true) |> Enum.map(&String.trim/1)
    from = Enum.find_index(lines, &(&1 == "alt Api.run()"))

    assert Enum.drop(lines, from) == [
             "alt Api.run()",
             "Note over p1: no implementation in the map",
             "end"
           ]

    # Where some of the map was not read, one may be there.
    half = Element.new("artifact", "s", "artifact", attributes: %{"unread" => "incomplete"})
    [d] = SdmapUml.sequences([half | elements], links, 3)
    assert d.text =~ "Note over p1: possibly no implementation in the map\n"

    # A concrete method that nothing overrides is a plain call.
    concrete =
      Enum.map(elements, fn
        %{key: "p.Api#run()"} = e -> %{e | attributes: %{}}
        e -> e
      end)

    assert Sequence.dispatches(concrete, links) == %{}
  end

  test "an abstract method that requests itself, such as of a declarative client, is a call" do
    {elements, links} = dispatching()
    links = Enum.reject(links, &(&1.type == "implements"))
    api = Enum.find(elements, &(&1.key == "p.Api#run()"))
    remote = element("operation", "http - GET /run", name: "GET /run")
    elements = elements ++ [remote]
    [d] = SdmapUml.sequences(elements, links ++ [Link.new("requests", api.id, remote.id)], 3)

    refute d.text =~ "alt "
    refute d.text =~ "no implementation in the map"
    assert d.text =~ "run#40;#41;\n"
    assert d.text =~ "GET /run"

    # Its request is the call's own, so it costs no level of depth.
    [shallow] =
      SdmapUml.sequences(elements, links ++ [Link.new("requests", api.id, remote.id)], 1)

    assert shallow.text =~ "GET /run"
  end

  test "a method inherited from a library type is no alternative, and without any a call" do
    {elements, links} = dispatching()

    inherited =
      Enum.map(elements, fn
        %{key: "p.Api#run()"} = e -> %{e | attributes: %{"inherited" => ["x.Lib"]}}
        e -> e
      end)

    [methods] = Map.values(Sequence.dispatches(inherited, links))
    assert Enum.map(methods, & &1.key) == ["p.One#run()", "p.Two#run()"]

    # Its code is not in the map, and nothing in the map implements it.
    alone = Enum.reject(links, &(&1.type == "implements"))
    assert Sequence.dispatches(inherited, alone) == %{}
  end

  test "an alternative is labelled with its class, a lambda's also with its line" do
    m = fn key, attributes -> element("function", key, name: key, attributes: attributes) end

    flow = %{
      "nodes" => [%{"kind" => "initial"}, %{"kind" => "call", "line" => 14}, %{"line" => 12}]
    }

    lambda = %{"access" => ["private", "static", "synthetic"], "control_flow" => flow}

    assert Sequence.alternative(m.("p.A#run()", %{}), "A") == "A"
    assert Sequence.alternative(m.("p.A#lambda$go$0()", lambda), "A") == "A λ:12"

    assert Sequence.alternative(m.("p.A#lambda$go$0()", Map.delete(lambda, "control_flow")), "A") ==
             "A λ"

    # A bridge is synthetic too, but no lambda body.
    assert Sequence.alternative(
             m.("p.A#run(Object)", %{"access" => ["bridge", "synthetic"]}),
             "A"
           ) == "A"
  end

  # The alt fragment of Api.run() in dispatching/1, with the body of a
  # lambda in A (line 12) that implements it and makes the given calls.
  defp lambda_alternative(calls, keep \\ & &1) do
    {elements, links} = dispatching()
    by_key = Map.new(elements, &{&1.key, &1})
    flow = %{"nodes" => [%{"kind" => "call", "line" => 12}]}
    access = ["private", "static", "synthetic"]

    lambda =
      element("function", "p.A#lambda$go$0()",
        name: "lambda$go$0()",
        parent: by_key["p.A"].id,
        attributes: %{"access" => access, "control_flow" => flow}
      )

    made =
      for {{key, attributes}, i} <- Enum.with_index(calls),
          do: Link.new("calls", lambda.id, by_key[key].id, Map.put(attributes, "order", i))

    links = [Link.new("implements", lambda.id, by_key["p.Api#run()"].id) | made] ++ keep.(links)
    elements = [lambda | elements]
    [d] = SdmapUml.sequences(elements, links, 3)

    tree =
      Sequence.tree(
        by_key["p.A#go()"],
        3,
        Map.new(elements, &{&1.id, &1}),
        Sequence.calls(links),
        %{},
        Sequence.dispatches(elements, links)
      )

    lines = d.text |> String.split("\n", trim: true) |> Enum.map(&String.trim/1)
    {Enum.drop_while(lines, &(not String.starts_with?(&1, "alt "))), tree}
  end

  test "the body of a lambda is one alternative with the calls it makes" do
    {lines, tree} = lambda_alternative([{"p.Two#help()", %{}}, {"p.One#run()", %{}}])

    # Not one alternative for each call of the body: its calls are the
    # caller's, and no message goes to the body itself.
    assert lines == [
             "alt Api.run(): A λ:12",
             "p1->>p2: help#40;#41;",
             "p1->>p3: run#40;#41;",
             "else One",
             "p1->>p3: run#40;#41;",
             "else Two",
             "p1->>p2: run#40;#41;",
             "p2->>p2: help#40;#41;",
             "end"
           ]

    assert [%{alternatives: [%{body: %{key: "p.A#lambda$go$0()"}, calls: [_, _]}, _, _]}] = tree
    assert Sequence.size(tree) == 6
  end

  test "a dispatched call of a lambda's body is a fragment in its alternative" do
    {lines, tree} = lambda_alternative([{"p.Base#run()", %{"dispatch" => true}}])

    assert lines == [
             "alt Api.run(): A λ:12",
             "alt Base.run(): Two",
             "p1->>p2: run#40;#41;",
             "p2->>p2: help#40;#41;",
             "end",
             "else One",
             "p1->>p3: run#40;#41;",
             "else Two",
             "p1->>p2: run#40;#41;",
             "p2->>p2: help#40;#41;",
             "end"
           ]

    assert Sequence.size(tree) == 7
  end

  test "the body of a lambda that makes no call is an empty alternative" do
    {lines, _tree} = lambda_alternative([])
    assert Enum.take(lines, 2) == ["alt Api.run(): A λ:12", "else One"]

    # Also where nothing else implements the method: it is implemented.
    {lines, tree} =
      lambda_alternative([], fn links -> Enum.reject(links, &(&1.type == "implements")) end)

    assert lines == ["alt Api.run(): A λ:12", "Note over p1: makes no calls", "end"]
    assert Sequence.size(tree) == 1
  end

  test "a concrete called method is one of the alternatives" do
    {elements, links} = dispatching()

    elements =
      Enum.map(elements, fn
        %{key: "p.Api#run()"} = e -> %{e | attributes: %{}}
        e -> e
      end)

    dispatches = Sequence.dispatches(elements, links)
    [methods] = Map.values(dispatches)
    assert Enum.map(methods, & &1.key) == ["p.Api#run()", "p.One#run()", "p.Two#run()"]
  end

  # Handler.handle(Object) of a generic interface, implemented by the bridge
  # Text.handle(Object), which calls Text.handle(String), which Sub
  # overrides; and by Odd.handle(Object), a bridge that calls nothing.
  defp bridged do
    pkg = element("namespace", "p")

    [handler, text, sub, odd] =
      for name <- ~w(Handler Text Sub Odd),
          do: element("unit", "p." <> name, name: name, parent: pkg.id)

    m = fn class, key, access ->
      element("function", key, name: key, parent: class.id, attributes: %{"access" => access})
    end

    handle = m.(handler, "p.Handler#handle(Object)", ["public", "abstract"])
    bridge = m.(text, "p.Text#handle(Object)", ["public", "synthetic", "bridge"])
    real = m.(text, "p.Text#handle(String)", ["public"])
    sub_real = m.(sub, "p.Sub#handle(String)", ["public"])
    odd_bridge = m.(odd, "p.Odd#handle(Object)", ["public", "synthetic", "bridge"])

    links = [
      Link.new("implements", bridge.id, handle.id),
      Link.new("implements", odd_bridge.id, handle.id),
      Link.new("overrides", sub_real.id, real.id),
      Link.new("calls", bridge.id, real.id, %{"order" => 0, "dispatch" => true})
    ]

    {[pkg, handler, text, sub, odd, handle, bridge, real, sub_real, odd_bridge], links, handle}
  end

  test "a bridge stands for the method it calls and those that override it" do
    {elements, links, handle} = bridged()
    keys = fn methods -> Enum.map(methods, & &1.key) end

    assert keys.(SdmapReach.Dispatch.implementations(elements, links)[handle.id]) == [
             "p.Odd#handle(Object)",
             "p.Text#handle(String)",
             "p.Sub#handle(String)"
           ]
  end

  property "the implementations do not depend on the order of elements and links" do
    {elements, links, _handle} = bridged()
    expected = SdmapReach.Dispatch.implementations(elements, links)

    check all(seed <- StreamData.integer(), max_runs: 50) do
      :rand.seed(:exsss, seed)

      assert SdmapReach.Dispatch.implementations(Enum.shuffle(elements), Enum.shuffle(links)) ==
               expected
    end
  end

  test "puts calls without order after those with it, by id" do
    {elements, links} = small()
    unordered = Enum.map(links, &%{&1 | attributes: %{}})
    calls = Sequence.calls(unordered)
    from = Enum.find(elements, &(&1.name == "a()")).id
    assert calls[from] == Enum.sort(calls[from])

    mixed =
      Sequence.calls([Link.new("calls", "m", "z", %{"order" => 0}), Link.new("calls", "m", "a")])

    assert mixed["m"] == ["z", "a"]
  end

  test "finds entry points from exposes and handles links" do
    {elements, links} = small()
    job = element("trigger", "schedule - job", name: "Job")
    by_name = Map.new(elements, &{&1.name, &1})

    entries =
      Sequence.entry_points(
        [job | elements],
        [Link.new("handles", by_name["y()"].id, job.id) | links]
      )

    assert Enum.map(entries, &{&1.element.name, &1.method.name}) == [
             {"GET /a", "a()"},
             {"Job", "y()"}
           ]
  end

  # A second service, S, serves the operation that B.z requests and
  # listens on the channel that A.y publishes to.
  defp across do
    {elements, links} = small()
    by_name = Map.new(elements, &{&1.name, &1})

    contract = fn type, concept, tech, address, source ->
      Element.new(type, source, SdmapSpec.Contract.key(tech, "ns", address),
        name: address,
        attributes: %{"contract" => SdmapSpec.Contract.attribute(concept, tech, "ns", address)}
      )
    end

    s = Element.new("unit", "inv", "q.S", name: "S", attributes: %{"kind" => "class"})
    get = Element.new("function", "inv", "q.S#get()", name: "get()", parent: s.id)
    on = Element.new("function", "inv", "q.S#on()", name: "on()", parent: s.id)
    requested = contract.("operation", "call", "http", "GET /stock", "app")
    served = contract.("operation", "call", "http", "GET /stock", "inv")
    published = contract.("channel", "message", "kafka", "orders", "app")
    heard = contract.("channel", "message", "kafka", "orders", "inv")

    {elements ++ [s, get, on, requested, served, published, heard],
     links ++
       [
         Link.new("requests", by_name["z()"].id, requested.id),
         Link.new("exposes", get.id, served.id),
         Link.new("publishes", by_name["y()"].id, published.id),
         Link.new("listens", on.id, heard.id),
         Link.new("calls", get.id, by_name["x()"].id, %{"order" => 0})
       ]}
  end

  test "a method behind a contract says that it goes on where the depth ends" do
    {elements, links} = across()

    text = fn depth ->
      [text] =
        for d <- SdmapUml.sequences(elements, links, depth), d.entry.name == "GET /a", do: d.text

      text
    end

    note = ~r/-->?>?.*|: get#40;#41;\n  Note right of p\d+: goes on, not shown\n/

    # Only get() of S calls something, on() does not.
    at = Enum.find(1..5, &(text.(&1) =~ note))
    assert text.(at) |> String.split("goes on, not shown") |> length() == 2
    refute text.(5) =~ "goes on, not shown"
  end

  test "code says what it does with data, and a routine of a database goes on" do
    method = Element.new("function", "s", "a.A#a()V", name: "a()")

    contract = fn type, name, technology, concept ->
      contract = %{"concept" => concept, "technology" => technology}
      Element.new(type, "s", name, name: name, attributes: %{"contract" => contract})
    end

    entry = contract.("operation", "GET /a", "http", "call")
    call = contract.("operation", "archive", "sql", "call")
    [orders, old] = for name <- ~w(orders old), do: contract.("dataset", name, "sql", "data")
    routine = Element.new("db_routine", "s", "archive()", name: "archive")

    links = [
      Link.new("exposes", method.id, entry.id),
      Link.new("reads", method.id, orders.id),
      Link.new("requests", method.id, call.id),
      Link.new("exposes", routine.id, call.id),
      Link.new("writes", routine.id, old.id, %{"deferred" => "transaction"})
    ]

    text = fn depth ->
      [d] = SdmapUml.sequences([method, entry, call, orders, old, routine], links, depth)
      d.text
    end

    assert text.(3) =~ ~r/ participant p(\d) as orders #40;sql#41;\n.* p1->>p\1: read\n/s
    assert text.(3) =~ ~r/->>p\d: archive\n.*->>p\d: write #40;at the end of the transaction#41;/s
    assert text.(1) =~ ~r/: archive\n  Note right of p\d: goes on, not shown/
  end

  test "names the contracts that the flow of an entry crosses, also deeper than it shows" do
    {elements, links} = small()
    by_name = Map.new(elements, &{&1.name, &1})

    remote =
      element("operation", SdmapSpec.Contract.key("http", "ns", "GET /far"),
        name: "GET /far",
        attributes: %{
          "contract" => SdmapSpec.Contract.attribute("call", "http", "ns", "GET /far")
        }
      )

    links = links ++ [Link.new("requests", by_name["z()"].id, remote.id)]

    [d] =
      for d <- SdmapUml.sequences(elements ++ [remote], links, 1), d.entry.name == "GET /a", do: d

    refute d.text =~ "GET /far"
    assert d.leaves == [%{contract: remote, open: true, happens: :always}]

    # However deep the flow reaches it.
    b = Enum.find(elements, &(&1.name == "B"))

    chain =
      for i <- 1..30,
          do: element("function", "p.B#c#{i}()", name: "c#{i}()", parent: b.id)

    deep =
      [Link.new("calls", by_name["z()"].id, hd(chain).id)] ++
        for(
          [from, to] <- Enum.chunk_every(chain, 2, 1, :discard),
          do: Link.new("calls", from.id, to.id)
        ) ++ [Link.new("requests", List.last(chain).id, remote.id)]

    [d] =
      for d <- SdmapUml.sequences(elements ++ chain ++ [remote], elem(small(deep), 1), 1),
          d.entry.name == "GET /a",
          do: d

    assert d.leaves == [%{contract: remote, open: true, happens: :always}]

    # Code of the map that serves a contract takes it on, and the flow
    # goes on in it.
    {elements, links} = across()
    on = Enum.find(elements, &(&1.name == "on()"))
    links = links ++ [Link.new("requests", on.id, remote.id)]

    [d] =
      for d <- SdmapUml.sequences(elements ++ [remote], links, 1),
          d.entry.name == "GET /a",
          do: d

    assert Enum.map(d.leaves, &{&1.contract.name, &1.open, &1.happens}) == [
             {"GET /far", true, :always},
             {"GET /stock", false, :always},
             {"orders", false, :always}
           ]
  end

  test "a contract shows its technology, so that a class and the event of its name differ" do
    artifact = element("artifact", "app.jar", name: "app")

    contract = fn type, concept, tech, address ->
      element(type, SdmapSpec.Contract.key(tech, "ns", address),
        name: address,
        attributes: %{"contract" => SdmapSpec.Contract.attribute(concept, tech, "ns", address)}
      )
    end

    class = fn name ->
      element("unit", "p." <> name, name: name, attributes: %{"kind" => "class"})
    end

    method = fn class, name ->
      element("function", "#{class.key}##{name}", name: name, parent: class.id)
    end

    [a, placed, l] = Enum.map(~w(A Placed L), class)
    [go, new, on] = [method.(a, "go()"), method.(placed, "Placed()"), method.(l, "on()")]
    endpoint = contract.("operation", "call", "http", "GET /a")
    event = contract.("channel", "message", "bus", "Placed")

    links = [
      Link.new("exposes", go.id, endpoint.id),
      Link.new("calls", go.id, new.id, %{"order" => 0}),
      Link.new("publishes", go.id, event.id),
      Link.new("listens", on.id, event.id)
    ]

    elements = [artifact, a, placed, l, go, new, on, endpoint, event]
    [d, heard] = SdmapUml.sequences(elements, links, 5)

    assert d.text =~
             "  participant p0 as GET /a #40;http#41;\n  participant p1 as A\n" <>
               "  participant p2 as Placed\n  participant p3 as Placed #40;bus#41;\n" <>
               "  participant p4 as L\n"

    # The message keeps the name alone.
    assert d.text =~ "  p1-)p3: Placed\n"

    # The lifeline that the diagram of the listener starts at has it too.
    assert heard.text =~ "  participant p0 as Placed #40;bus#41;\n  participant p1 as L\n"
  end

  test "says when a listener runs, and what is only sent if the method fails" do
    {elements, links} = across()
    name = Map.new(elements, &{&1.id, &1.name})

    text = fn sent, heard ->
      links =
        for l <- links do
          case l.type do
            "publishes" -> Link.new(l.type, l.from, l.to, sent)
            "listens" -> Link.new(l.type, l.from, l.to, heard)
            _ -> l
          end
        end

      [d | _] = SdmapUml.sequences(elements, links, 5)
      assert name[d.entry.id] == "GET /a"
      d.text
    end

    heard = text.(%{}, %{"phase" => "after_commit", "condition" => "#order.paid"})
    assert heard =~ "-)p4: on#40;#41; #40;possible, after commit, if #35;order.paid#41;\n"

    # What the framework sends is behind the steps of the method, not at a node of it.
    returned = text.(%{"phase" => "after_returning"}, %{})
    assert returned == text.(%{}, %{})

    # As for a message that surely comes, in a frame of its own.
    dead = text.(%{"phase" => "after_throwing"}, %{})

    assert dead =~
             ~r/  opt if it fails\n    p1-\)p3: orders\n    p3-\)p4: on#40;#41;\n(.*\n)*?  end\n/

    refute returned =~ "if it fails"
  end

  test "crosses contracts to the methods on the other side" do
    {elements, links} = across()
    [d | _] = SdmapUml.sequences(elements, links, 5)

    assert d.text =~
             "participant p3 as orders #40;kafka#41;\n  participant p4 as S\n" <>
               "  participant p5 as GET /stock #40;http#41;\n"

    assert messages(d.text) == [
             "p0->>p1: a#40;#41;",
             "p1->>p2: x#40;#41;",
             "p2->>p1: a#40;#41;",
             "Note right of p1: recursion",
             "p1->>p1: y#40;#41;",
             "p1-)p3: orders",
             "p3-)p4: on#40;#41;",
             "p1->>p2: z#40;#41;",
             "p2->>p5: GET /stock",
             "p5->>p4: get#40;#41;",
             "p4->>p2: x#40;#41;",
             "p2->>p1: a#40;#41;",
             "Note right of p1: recursion"
           ]
  end

  # A method that publishes Placed, calls S.reserve() and publishes Billed,
  # on lines 10 to 12: the event it publishes last is the first by name.
  # `flow?`: whether the map has its control flow; `lines?`: whether the
  # links say where the code publishes.
  defp in_turn(flow?, lines?) do
    contract = fn name ->
      element("channel", SdmapSpec.Contract.key("bus", "ns", name),
        name: name,
        attributes: %{"contract" => SdmapSpec.Contract.attribute("message", "bus", "ns", name)}
      )
    end

    class = fn name ->
      element("unit", "p." <> name, name: name, attributes: %{"kind" => "class"})
    end

    call = fn method, line -> %{"kind" => "call", "method" => method, "line" => line} end

    nodes =
      [%{"kind" => "initial"}, call.("lib.Bus#send()", 10), call.("p.S#reserve()", 11)] ++
        [call.("lib.Bus#send()", 12), %{"kind" => "final"}]

    [a, s] = Enum.map(~w(A S), class)
    flow = if flow?, do: %{"control_flow" => %{"nodes" => nodes, "edges" => []}}, else: %{}
    go = element("function", "p.A#go()", name: "go()", parent: a.id, attributes: flow)
    reserve = element("function", "p.S#reserve()", name: "reserve()", parent: s.id)
    endpoint = element("operation", "http - GET /a", name: "GET /a")
    [placed, billed] = Enum.map(~w(Placed Billed), contract)
    at = fn line -> if lines?, do: %{"lines" => [line]}, else: %{} end

    links = [
      Link.new("exposes", go.id, endpoint.id),
      Link.new("calls", go.id, reserve.id, %{"order" => 0}),
      Link.new("publishes", go.id, placed.id, at.(10)),
      Link.new("publishes", go.id, billed.id, at.(12))
    ]

    {[element("artifact", "app.jar", name: "app"), a, s, go, reserve, endpoint, placed, billed],
     links}
  end

  test "a contract stands where the code uses it, among the calls and not by its name" do
    {elements, links} = in_turn(true, true)
    [d] = SdmapUml.sequences(elements, links, 5)

    assert messages(d.text) == [
             "p0->>p1: go#40;#41;",
             "p1-)p2: Placed",
             "Note right of p2: no listener in the map",
             "p1->>p3: reserve#40;#41;",
             "p1-)p4: Billed",
             "Note right of p4: no listener in the map"
           ]
  end

  test "a contract without a place in the code stands behind the calls, by its name" do
    behind = [
      "p0->>p1: go#40;#41;",
      "p1->>p2: reserve#40;#41;",
      "p1-)p3: Billed",
      "Note right of p3: no listener in the map",
      "p1-)p4: Placed",
      "Note right of p4: no listener in the map"
    ]

    for {flow?, lines?} <- [{false, true}, {true, false}, {false, false}] do
      {elements, links} = in_turn(flow?, lines?)
      [d] = SdmapUml.sequences(elements, links, 5)
      assert messages(d.text) == behind
    end
  end

  # A class of a JAR that two applications contain: it is in the map once
  # and publishes to the channel of each, and each has a listener.
  defp shared do
    class = fn source, name ->
      Element.new("unit", source, "q." <> name, name: name, attributes: %{"kind" => "class"})
    end

    method = fn class, name ->
      Element.new("function", class.source, class.key <> "#" <> name,
        name: name,
        parent: class.id
      )
    end

    contract = fn type, concept, tech, source, address ->
      Element.new(type, source, SdmapSpec.Contract.key(tech, source, address),
        name: address,
        attributes: %{"contract" => SdmapSpec.Contract.attribute(concept, tech, source, address)}
      )
    end

    module = class.("jar", "Module")
    place = method.(module, "place()")

    per_application =
      for source <- ["app", "worker"] do
        api = class.(source, String.capitalize(source) <> "Api")
        entry = method.(api, "order()")
        listener = class.(source, String.capitalize(source) <> "Listener")
        heard = method.(listener, "heard()")
        endpoint = contract.("operation", "call", "http", source, "POST /" <> source)
        placed = contract.("channel", "message", "spring_event", source, "Placed")

        {[api, entry, listener, heard, endpoint, placed],
         [
           Link.new("exposes", entry.id, endpoint.id),
           Link.new("calls", entry.id, place.id, %{"order" => 0}),
           Link.new("publishes", place.id, placed.id),
           Link.new("listens", heard.id, placed.id)
         ]}
      end

    {[module, place | Enum.flat_map(per_application, &elem(&1, 0))],
     Enum.flat_map(per_application, &elem(&1, 1)), place}
  end

  test "code that two applications share publishes to the channel of the one the chain is in" do
    {elements, links, place} = shared()
    diagrams = Map.new(SdmapUml.sequences(elements, links, 5), &{List.last(&1.path), &1.text})

    for {source, other} <- [{"app", "worker"}, {"worker", "app"}] do
      text = diagrams["POST /" <> source]
      assert text =~ "participant p4 as #{String.capitalize(source)}Listener\n"
      refute text =~ String.capitalize(other) <> "Listener"

      assert messages(text) == [
               "p0->>p1: order#40;#41;",
               "p1->>p2: place#40;#41;",
               "p2-)p3: Placed",
               "p3-)p4: heard#40;#41;"
             ]
    end

    # Started from the shared code, the application is not known: both.
    by_id = Map.new(elements, &{&1.id, &1})
    crossings = Sequence.crossings(elements, links)
    tree = Sequence.tree(place, 5, by_id, Sequence.calls(links), crossings)
    assert tree |> Enum.map(& &1.contract.source) |> Enum.sort() == ["app", "worker"]

    assert Map.new(crossings[place.id], &{&1.contract.source, &1.others}) ==
             %{"app" => ["worker"], "worker" => ["app"]}
  end

  test "a synchronous listener gets a synchronous message, and so does its channel" do
    {elements, links} = across()

    links =
      for l <- links do
        if l.type == "listens", do: %{l | attributes: %{"synchronous" => true}}, else: l
      end

    [d | _] = SdmapUml.sequences(elements, links, 5)
    assert "p1->>p3: orders" in messages(d.text)
    assert "p3->>p4: on#40;#41;" in messages(d.text)
  end

  test "the message to a listener that may not receive it says so" do
    {elements, links} = across()

    links =
      for l <- links do
        if l.type == "listens", do: %{l | attributes: %{"heuristic" => true}}, else: l
      end

    [d | _] = SdmapUml.sequences(elements, links, 5)
    assert "p1-)p3: orders" in messages(d.text)
    assert "p3-)p4: on#40;#41; #40;possible#41;" in messages(d.text)
  end

  test "a method that only a pattern joins with the request says so" do
    {elements, links} = across()
    offered = for l <- links, l.type == "exposes", do: l.to
    asked = Enum.find(elements, &(&1.name == "GET /stock" and &1.id in offered))
    contract = %{asked.attributes["contract"] | "id" => "GET /{name}"}
    pattern = %{asked | id: "pattern", attributes: %{"contract" => contract}}

    links =
      for(
        l <- links,
        do: if(l.type == "exposes" and l.to == asked.id, do: %{l | to: pattern.id}, else: l)
      )

    joined = [Link.new("matches", asked.id, pattern.id) | links]
    [d | _] = SdmapUml.sequences([pattern | elements], joined, 5)
    assert "p5->>p4: get#40;#41; #40;possible#41;" in messages(d.text)

    # Nothing else joins them.
    [d | _] = SdmapUml.sequences([pattern | elements], links, 5)
    refute d.text =~ "get#40;"
  end

  test "an entry whose link names the calls that serve it shows only these" do
    {elements, links} = sample_app()
    endpoint = Enum.find(elements, &(&1.name == "GET /owners/{id}"))

    welcome =
      Enum.find(elements, &(&1.type == "function" and String.starts_with?(&1.name, "welcome")))

    show = Enum.find(links, &(&1.type == "exposes" and &1.to == endpoint.id)).from

    with_calls = fn calls ->
      links =
        for l <- links do
          if l.type == "exposes" and l.to == endpoint.id,
            do: %{l | attributes: Map.put(l.attributes, "calls", calls)},
            else: l
        end

      [d] =
        for d <- SdmapUml.sequences(elements, links, 1),
            d.path == ["Sequences", endpoint.name],
            do: d

      messages(d.text)
    end

    assert with_calls.(%{show => [welcome.id]}) == [
             "p0->>p1: show#40;id: long#41;: String",
             "p1->>p2: welcome#40;id: long#41;: String",
             "Note right of p2: goes on, not shown"
           ]

    assert with_calls.(%{show => []}) == ["p0->>p1: show#40;id: long#41;: String"]
    # Without calls that serve the entry, welcome() does not go on.
    assert with_calls.(%{welcome.id => []}) ++ ["Note right of p2: goes on, not shown"] ==
             with_calls.(nil)
  end

  test "listeners are entry points" do
    {elements, links} = across()

    assert Enum.map(Sequence.entry_points(elements, links), &{&1.element.name, &1.method.name}) ==
             [{"GET /a", "a()"}, {"GET /stock", "get()"}, {"orders", "on()"}]
  end

  test "the public Java API is an entry point only where the map exposes nothing else" do
    {elements, links} = across()
    s = Enum.find(elements, &(&1.name == "S"))
    get = Enum.find(elements, &(&1.name == "get()"))
    address = SdmapSpec.Contract.java_address("q.S", "get", "()V")

    api =
      Element.new("operation", "inv", SdmapSpec.Contract.key("java", "g:a", address),
        name: "S.get()",
        parent: s.id,
        attributes: %{"contract" => SdmapSpec.Contract.attribute("call", "java", "g:a", address)}
      )

    elements = [api | elements]
    links = [Link.new("exposes", get.id, api.id) | links]

    assert Enum.map(Sequence.entry_points(elements, links), & &1.element.name) ==
             ["GET /a", "GET /stock", "orders"]

    # A library: only its API.
    library = Enum.filter(elements, &(&1.type in ["unit", "function"] or &1.id == api.id))
    assert [%{element: ^api, method: ^get}] = Sequence.entry_points(library, links)
  end

  test "stops at the maximum number of messages and says so" do
    {elements, links} = small()
    a = Enum.find(elements, &(&1.name == "a()"))
    b = Enum.find(elements, &(&1.name == "B"))

    many =
      for i <- 1..(Sequence.max_messages() + 50) do
        element("function", "p.B#m#{i}()", name: "m#{i}()", parent: b.id)
      end

    calls =
      for {m, i} <- Enum.with_index(many), do: Link.new("calls", a.id, m.id, %{"order" => 10 + i})

    [d] = SdmapUml.sequences(elements ++ many, links ++ calls, 1)

    # The entry message plus the limit.
    assert length(Regex.scan(~r/->>/, d.text)) == Sequence.max_messages() + 1
    assert d.text =~ "Note over p1: more calls not shown\n"

    # Exactly the maximum is not cut.
    exact = Enum.take(calls, Sequence.max_messages() - 3)
    [d] = SdmapUml.sequences(elements ++ many, links ++ exact, 1)
    assert length(Regex.scan(~r/->>/, d.text)) == Sequence.max_messages() + 1
    refute d.text =~ "more calls not shown"
  end

  test "calls that prepare a message are one note on the caller" do
    artifact = element("artifact", "app.jar", name: "app")
    pkg = element("namespace", "p", parent: artifact.id)
    class = fn key, name -> element("unit", key, name: name, parent: pkg.id) end

    [a, b, hello, builder] = [
      class.("p.A", "A"),
      class.("p.B", "B"),
      class.("p.Hello", "Hello"),
      class.("p.Hello$Builder", "Hello.Builder")
    ]

    m = fn class, key, name -> element("function", key, name: name, parent: class.id) end
    go = m.(a, "p.A#go()V", "go()")
    new = m.(hello, "p.Hello#newBuilder()Lp/Hello$Builder;", "newBuilder()")
    set = m.(builder, "p.Hello$Builder#setName(Ljava/lang/String;)Lp/Hello$Builder;", "setName()")
    build = m.(builder, "p.Hello$Builder#build()Lp/Hello;", "build()")
    get = m.(hello, "p.Hello#getName()Ljava/lang/String;", "getName()")
    send = m.(b, "p.B#send(Lp/Hello;)V", "send()")
    endpoint = element("operation", "http - GET /go", name: "GET /go", parent: artifact.id)

    data_type =
      element("data_type", "grpc x.Hello",
        name: "Hello",
        parent: artifact.id,
        attributes: %{"java" => %{"class" => "p.Hello", "builder" => "p.Hello$Builder"}}
      )

    calls =
      [new, set, build, send, get]
      |> Enum.with_index()
      |> Enum.map(fn {to, i} -> Link.new("calls", go.id, to.id, %{"order" => i}) end)

    elements = [artifact, pkg, a, b, hello, builder, go, new, set, build, get, send, endpoint]
    links = [Link.new("exposes", go.id, endpoint.id) | calls]

    [d] = SdmapUml.sequences([data_type | elements], links, 2)

    assert messages(d.text) == [
             "p0->>p1: go#40;#41;",
             "Note over p1: Prepare Hello",
             "p1->>p2: send#40;#41;",
             "p1->>p3: getName#40;#41;"
           ]

    # The builder is no lifeline; without the data type, each call is a message.
    refute d.text =~ "Hello.Builder"
    [d] = SdmapUml.sequences(elements, links, 2)
    assert length(messages(d.text)) == 6
  end

  # Every line a sequence diagram can have.
  @text "(?:[A-Za-z0-9 _.,:=/@'\\-«»]|#\\d+;)"
  @lines [
    ~r/\AsequenceDiagram\z/u,
    ~r/\A  participant p\d+ as #{@text}+\z/u,
    ~r/\A  p\d+->>p\d+: #{@text}+\z/u,
    ~r/\A  Note right of p\d+: recursion\z/u,
    ~r/\A  Note over p\d+: more calls not shown\z/u,
    ~r/\A  Note right of p\d+: goes on, not shown\z/u,
    ~r/\A  Note over p\d+: Prepare #{@text}+\z/u
  ]

  property "writes only well-formed lines and does not depend on input order" do
    check all({elements, links} <- hostile_map(), seed <- StreamData.integer(), max_runs: 50) do
      # Every method an entry point, so that the hostile calls are drawn.
      endpoint = element("operation", "http - GET /entry", name: "GET /entry")

      exposes =
        for e <- elements, e.type == "function", do: Link.new("exposes", e.id, endpoint.id)

      elements = [endpoint | elements]
      links = links ++ exposes
      expected = SdmapUml.sequences(elements, links, 3)

      for d <- expected, line <- String.split(d.text, "\n", trim: true) do
        assert Enum.any?(@lines, &Regex.match?(&1, line)), "unexpected line #{inspect(line)}"
      end

      :rand.seed(:exsss, seed)
      assert SdmapUml.sequences(Enum.shuffle(elements), Enum.shuffle(links), 3) == expected
    end
  end

  defp messages(text) do
    text
    |> String.split("\n", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.filter(&(&1 =~ ~r/->>|-\)|\ANote /))
  end
end
