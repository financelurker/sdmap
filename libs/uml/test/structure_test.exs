# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.StructureTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.{Element, Link}
  alias SdmapUml.{Mermaid, Structure}

  doctest Structure

  defp class(key, kind, fields, extra \\ %{}) do
    %Element{
      id: "class " <> key,
      type: "unit",
      key: key,
      name: key |> String.split([".", "$"]) |> List.last(),
      source: "s",
      attributes: Map.merge(%{"kind" => kind, "fields" => fields}, extra)
    }
  end

  defp field(name, type, access \\ ["private"], generic \\ nil) do
    %{"name" => name, "type" => type, "access" => access}
    |> then(&if(generic, do: Map.put(&1, "generic_type", generic), else: &1))
  end

  defp method(key, name, attributes),
    do: %Element{
      id: "method " <> key,
      type: "function",
      key: key,
      name: name,
      source: "s",
      attributes: attributes
    }

  # The artifact, with what the generic types that the code names hold.
  defp artifact(containers) do
    %Element{
      id: "artifact",
      type: "artifact",
      key: "artifact",
      name: "app",
      source: "s",
      attributes: %{"containers" => containers}
    }
  end

  defp java do
    artifact(%{
      "java.util.List" => %{"holds" => "many"},
      "java.util.Map" => %{"holds" => "many", "argument" => 1},
      "java.util.Optional" => %{"holds" => "optional"},
      "org.springframework.http.ResponseEntity" => %{"holds" => "one"}
    })
  end

  defp owner_world do
    owner =
      class(
        "a.Owner",
        "record",
        [
          field("id", "long"),
          field("name", "java.lang.String"),
          field("status", "a.Owner$Status"),
          field("pets", "java.util.List", ["private"], "java.util.List<a.Pet>"),
          field("COUNT", "int", ["static"])
        ],
        %{"super" => "java.lang.Record"}
      )

    status =
      class("a.Owner$Status", "enum", [
        field("ACTIVE", "a.Owner$Status", ["public", "static", "final", "enum"]),
        field("ARCHIVED", "a.Owner$Status", ["public", "static", "final", "enum"]),
        field("$VALUES", "a.Owner$Status[]", ["private", "static", "synthetic"])
      ])

    pet =
      class("a.Pet", "class", [field("owner", "a.Owner"), field("tags", "java.lang.String[]")], %{
        "super" => "a.Animal"
      })

    animal =
      class("a.Animal", "class", [field("name", "java.lang.String", ["protected"])], %{
        "stored_as" => "entity"
      })

    find =
      method("a.Repo#findById(J)Ljava/util/Optional;", "findById(long)", %{
        "parameters" => ["long"],
        "parameter_names" => ["id"],
        "returns" => "java.util.Optional",
        "generic_returns" => "java.util.Optional<a.Owner>"
      })

    {[java(), owner, status, pet, animal, find], find}
  end

  test "a method: parameters box, every reachable class once, associations with multiplicities" do
    {elements, find} = owner_world()
    s = Structure.of(find, Structure.resolver(elements, []))

    assert Enum.map(s.nodes, &{&1.name, &1.stereotype}) == [
             {"findById", "parameters"},
             {"Owner", "record"},
             {"Owner.Status", "enumeration"},
             {"Pet", nil},
             {"Animal", "entity"}
           ]

    assert hd(s.nodes).members == [
             %{name: "id", type: "long", visibility: nil, result: false},
             %{name: "result", type: "Optional<Owner>", visibility: nil, result: true}
           ]

    assert Enum.map(Enum.at(s.nodes, 1).members, &{&1.visibility, &1.name, &1.type}) == [
             {"-", "id", "long"},
             {"-", "name", "String"},
             {"-", "status", "Owner.Status"},
             {"-", "pets", "List<Pet>"}
           ]

    assert Enum.map(Enum.at(s.nodes, 2).members, & &1.name) == ["ACTIVE", "ARCHIVED"]

    assert Enum.map(s.edges, &{&1.from, &1.to, &1.kind, &1.role, &1.multiplicity}) == [
             {"parameters method a.Repo#findById(J)Ljava/util/Optional;", "class a.Owner",
              :association, "result", "0..1"},
             {"class a.Owner", "class a.Owner$Status", :association, "status", "1"},
             {"class a.Owner", "class a.Pet", :association, "pets", "0..*"},
             {"class a.Pet", "class a.Owner", :association, "owner", "1"},
             {"class a.Pet", "class a.Animal", :generalization, nil, nil}
           ]

    assert s.omitted == 0
  end

  test "the Mermaid class diagram" do
    {elements, find} = owner_world()
    text = find |> Structure.of(Structure.resolver(elements, [])) |> Mermaid.structure()

    assert text == """
           classDiagram
             direction TB
             class s0["findById"] {
               <<parameters>>
               id : long
               #8594; result : Optional#60;Owner#62;
             }
             class s1["Owner"] {
               <<record>>
               -id : long
               -name : String
               -status : Owner.Status
               -pets : List#60;Pet#62;
             }
             class s2["Owner.Status"] {
               <<enumeration>>
               ACTIVE
               ARCHIVED
             }
             class s3["Pet"] {
               -owner : Owner
               -tags : String#91;#93;
             }
             class s4["Animal"] {
               <<entity>>
               #name : String
             }
             s0 --> "0..1" s1 : result
             s1 --> "1" s2 : status
             s1 --> "0..*" s3 : pets
             s3 --> "1" s1 : owner
             s3 --|> s4
           """
  end

  test "a method that refers to no class of the map has no structure" do
    m =
      method("a.C#ping()Ljava/lang/String;", "ping()", %{
        "parameters" => [],
        "returns" => "java.lang.String"
      })

    assert Structure.of(m, Structure.resolver([], [])) == nil
  end

  test "a class is its own root; containers unwrap to multiplicities" do
    pet = class("a.Pet", "class", [])

    holder =
      class("a.Holder", "class", [
        field("byName", "java.util.Map", ["private"], "java.util.Map<java.lang.String, a.Pet>"),
        field(
          "maybe",
          "java.util.Optional",
          ["private"],
          "java.util.Optional<java.util.List<a.Pet>>"
        ),
        field("later", "java.util.Optional", ["private"], "java.util.Optional<a.Pet>"),
        field(
          "wrapped",
          "org.springframework.http.ResponseEntity",
          ["private"],
          "org.springframework.http.ResponseEntity<a.Pet>"
        ),
        field("any", "java.util.List", ["private"], "java.util.List<? extends a.Pet>"),
        field("erased", "java.util.List"),
        field("variable", "java.lang.Object", ["private"], "T")
      ])

    s = Structure.of(holder, Structure.resolver([java(), pet, holder], []))

    assert Enum.map(s.edges, &{&1.role, &1.multiplicity}) == [
             {"byName", "0..*"},
             {"maybe", "0..*"},
             {"later", "0..1"},
             {"wrapped", "1"},
             {"any", "0..*"}
           ]

    assert length(s.nodes) == 2
  end

  test "containers of any language unwrap; a type that none describes does not" do
    pet = class("Zoo.Pet", "struct", [])

    holder =
      class("Zoo.Cage", "struct", [
        field("pets", "Zoo.Herd<Zoo.Pet>"),
        field("by_age", "Zoo.Index<Zoo.Age, Zoo.Pet>"),
        field("guest", "Zoo.Maybe<Zoo.Pet>"),
        field("later", "Zoo.Promise<Zoo.Pet>"),
        field("short", "Zoo.Index<Zoo.Pet>"),
        field("unknown", "Zoo.Rule<Zoo.Pet>")
      ])

    zoo =
      artifact(%{
        "Zoo.Herd" => %{"holds" => "many"},
        "Zoo.Index" => %{"holds" => "many", "argument" => 1},
        "Zoo.Maybe" => %{"holds" => "optional"},
        "Zoo.Promise" => %{"holds" => "one"}
      })

    edges = fn elements ->
      s = Structure.of(holder, Structure.resolver(elements, []))
      Enum.map(s.edges, &{&1.role, &1.multiplicity})
    end

    assert edges.([zoo, pet, holder]) == [
             {"pets", "0..*"},
             {"by_age", "0..*"},
             {"guest", "0..1"},
             {"later", "1"}
           ]

    assert edges.([pet, holder]) == []
  end

  test "a bean's box has its name and the fields and references of the classes it represents" do
    # A repository is an interface and what implements it.
    api = class("x.Carts", "interface", [])
    impl = class("x.CartsImpl", "class", [field("source", "x.Source"), field("size", "int")])
    source = class("x.Source", "class", [])
    page = class("x.Page", "class", [field("template", "java.lang.String")])

    bean = %{class("x.Carts", "component", []) | id: "bean carts", type: "component"}
    view = %{class("x.Page", "component", []) | id: "bean page", type: "template"}

    links = [
      Link.new("represents", bean.id, impl.id),
      Link.new("represents", bean.id, api.id),
      Link.new("represents", view.id, "file page")
    ]

    file = %{page | id: "file page", type: "resource_file"}
    use = class("x.Use", "class", [field("carts", "x.Carts")])
    elements = [api, impl, source, bean, view, file, use]
    resolve = Structure.resolver(elements, links)
    s = Structure.of(use, resolve)

    assert Enum.map(s.nodes, &{&1.id, &1.name, Enum.map(&1.members, fn m -> m.name end)}) == [
             {use.id, "Use", ["carts"]},
             {bean.id, "Carts", ["source", "size"]},
             {source.id, "Source", []}
           ]

    assert Enum.map(s.edges, &{&1.from, &1.role, &1.to}) == [
             {use.id, "carts", bean.id},
             {bean.id, "source", source.id}
           ]

    assert Mermaid.structure(s) =~ "-source : Source"

    # From the bean itself; what stands for no class has no structure.
    assert %{root: "bean carts", nodes: [_, _]} = Structure.of(bean, resolve)
    assert Structure.of(view, resolve) == nil
  end

  test "a class that a gRPC data type represents is shown as the message" do
    order = class("x.Order", "class", [field("bitField0_", "int")])
    line = class("x.Order$Line", "class", [])

    order_type = %Element{
      id: "dt order",
      type: "data_type",
      key: "grpc p.Order",
      name: "Order",
      source: "s",
      layers: ["grpc"],
      attributes: %{
        "grpc" => %{
          "kind" => "message",
          "name" => "p.Order",
          "fields" => [
            %{"name" => "id", "number" => 1, "type" => "string", "label" => "optional"},
            %{
              "name" => "lines",
              "number" => 2,
              "type" => "p.Order.Line",
              "label" => "repeated",
              "ref" => "p.Order.Line"
            },
            %{
              "name" => "state",
              "number" => 3,
              "type" => "p.State",
              "label" => "optional",
              "ref" => "p.State",
              "always_set" => true
            },
            %{
              "name" => "tags",
              "number" => 4,
              "type" => "p.Order.Line",
              "label" => "map",
              "key_type" => "string",
              "ref" => "p.Order.Line"
            },
            %{
              "name" => "first",
              "number" => 5,
              "type" => "p.Order.Line",
              "label" => "optional",
              "ref" => "p.Order.Line"
            },
            %{
              "name" => "at",
              "number" => 6,
              "type" => "google.protobuf.Timestamp",
              "label" => "optional",
              "ref" => "google.protobuf.Timestamp"
            }
          ]
        },
        "java" => %{"class" => "x.Order"}
      }
    }

    line_type = %Element{
      id: "dt line",
      type: "data_type",
      key: "grpc p.Order.Line",
      name: "Order.Line",
      source: "s",
      layers: ["grpc"],
      attributes: %{"grpc" => %{"kind" => "message", "fields" => []}}
    }

    state_type = %Element{
      id: "dt state",
      type: "data_type",
      key: "grpc p.State",
      name: "State",
      source: "s",
      layers: ["grpc"],
      attributes: %{
        "grpc" => %{"kind" => "enum", "values" => [%{"name" => "NEW", "number" => 0}]}
      }
    }

    elements = [order, line, order_type, line_type, state_type]

    links = [
      Link.new("represents", "dt order", order.id),
      Link.new("represents", "dt line", line.id)
    ]

    s = Structure.of(order, Structure.resolver(elements, links))

    assert Enum.map(s.nodes, &{&1.name, &1.stereotype}) == [
             {"Order", "message"},
             {"Order.Line", "message"},
             {"State", "enumeration"}
           ]

    assert Enum.map(hd(s.nodes).members, & &1.type) == [
             "string",
             "repeated Line",
             "State",
             "map<string, Line>",
             "Line",
             "Timestamp"
           ]

    assert Enum.map(s.edges, &{&1.role, &1.to, &1.multiplicity}) == [
             {"lines", "dt line", "0..*"},
             {"state", "dt state", "1"},
             {"tags", "dt line", "0..*"},
             {"first", "dt line", "0..1"}
           ]
  end

  test "a class shows what it is stored as, whatever says so" do
    for {stored_as, stereotype} <- [{"entity", "entity"}, {"embedded", "embeddable"}, {nil, nil}] do
      class = class("Zoo.Pet", "struct", [], %{"stored_as" => stored_as})
      assert [%{stereotype: ^stereotype}] = Structure.of(class, Structure.resolver([], [])).nodes
    end
  end

  test "a data type of a JSON schema shows its fields and refers to the data types they name" do
    base = "https://example.com/order.schema.json"

    type = fn pointer, name, described ->
      %Element{
        id: "dt " <> name,
        type: "data_type",
        key: "json_schema " <> base <> pointer,
        name: name,
        source: "s",
        layers: ["json_schema"],
        attributes: %{"json_schema" => described}
      }
    end

    order =
      type.("", "Order", %{
        "kind" => "object",
        "fields" => [
          %{"name" => "version", "type" => ~s("1.0"), "label" => "optional"},
          %{"name" => "id", "type" => "id", "label" => "required"},
          %{
            "name" => "lines",
            "type" => "line",
            "label" => "repeated",
            "ref" => base <> "#/$defs/line"
          },
          %{
            "name" => "state",
            "type" => "state",
            "label" => "required",
            "ref" => base <> "#/properties/state"
          },
          %{"name" => "gone", "type" => "x", "label" => "optional", "ref" => base <> "#/$defs/x"}
        ]
      })

    line = type.("#/$defs/line", "line", %{"kind" => "object", "fields" => []})

    state =
      type.("#/properties/state", "state", %{"kind" => "enum", "values" => [%{"name" => "open"}]})

    s = Structure.of(order, Structure.resolver([order, line, state], []))

    assert Enum.map(s.nodes, &{&1.name, &1.stereotype}) == [
             {"Order", "object"},
             {"line", "object"},
             {"state", "enumeration"}
           ]

    assert Enum.map(hd(s.nodes).members, &{&1.name, &1.type}) == [
             {"version", ~s("1.0")},
             {"id", "id"},
             {"lines", "repeated line"},
             {"state", "state"},
             {"gone", "x"}
           ]

    assert Enum.map(s.edges, &{&1.role, &1.to, &1.multiplicity}) == [
             {"lines", "dt line", "0..*"},
             {"state", "dt state", "1"}
           ]
  end

  test "Mermaid text tells classes of the same name apart by their package" do
    use = class("a.Use", "class", [field("x", "b.Tax"), field("y", "c.Tax"), field("z", "c.Fee")])
    elements = [use | for(k <- ~w(b.Tax c.Tax c.Fee), do: class(k, "class", []))]
    s = Structure.of(use, Structure.resolver(elements, []))

    names =
      for [_, name] <- Regex.scan(~r/class s\d+\["([^"]+)"\]/, Mermaid.structure(s)), do: name

    assert Enum.sort(names) == ["Fee", "Use", "b.Tax", "c.Tax"]
  end

  test "at most #{Structure.max_nodes()} boxes; what they refer to is counted" do
    chain =
      for i <- 0..(Structure.max_nodes() + 9) do
        class("a.C#{i}", "class", [field("next", "a.C#{i + 1}"), field("other", "a.D#{i}")])
      end

    s = Structure.of(hd(chain), Structure.resolver(chain, []))
    assert length(s.nodes) == Structure.max_nodes()
    assert s.omitted == 1
    assert Mermaid.structure(s) =~ ~s(note "at least 1 more classes not shown")
  end

  test "Mermaid text shows as many classes as Mermaid draws, and counts the others" do
    fields = for i <- 1..40, do: field("field#{i}", "java.lang.String")
    chain = for i <- 0..99, do: class("a.C#{i}", "class", [field("next", "a.C#{i + 1}") | fields])

    s = Structure.of(hd(chain), Structure.resolver(chain, []))
    assert length(s.nodes) == 100
    text = Mermaid.structure(s)
    assert byte_size(text) <= Mermaid.max_text()
    shown = length(Regex.scan(~r/^  class /m, text))
    assert shown in 50..99
    assert text =~ ~s(note "#{100 - shown} more classes not shown")
    assert length(Regex.scan(~r/-->/, text)) == shown - 1
  end

  test "type texts that are too long or too deep are not parsed" do
    assert Structure.parse(String.duplicate("a.B<", 40) <> "C" <> String.duplicate(">", 40)) ==
             :error

    assert Structure.parse(String.duplicate("x", 5_000)) == :error
    assert Structure.parse("a.B<") == :error
    assert Structure.parse("a.B<C>>") == :error
    assert {:ok, {:type, "int", [], 2}} = Structure.parse("int[][]")
  end

  property "the order of the elements does not change the structure" do
    {elements, find} = owner_world()
    expected = Structure.of(find, Structure.resolver(elements, []))

    check all(shuffled <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1)) do
      assert Structure.of(find, Structure.resolver(shuffled, [])) == expected
    end
  end
end
