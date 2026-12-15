# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJavaArchive.ClassFileTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmJavaArchive.TestHelper

  alias SdmJavaArchive.{ClassFile, Descriptor, ModifiedUtf8, Zip}

  doctest ClassFile
  doctest Descriptor
  doctest ModifiedUtf8

  defp class_bytes(name) do
    jar = fixture()
    {:ok, entries, _} = Zip.entries(jar)

    entry =
      Enum.find(
        entries,
        &(&1.name == "BOOT-INF/classes/" <> String.replace(name, ".", "/") <> ".class")
      )

    {:ok, bytes} = Zip.read(jar, entry)
    bytes
  end

  test "reads class, fields, methods, annotations and calls" do
    {:ok, c} = ClassFile.parse(class_bytes("org.sdm.sample.owner.OwnerService"))
    assert c.name == "org.sdm.sample.owner.OwnerService"
    assert c.kind == "class"
    assert c.super == "java.lang.Object"

    assert c.annotations == [
             %{"type" => "org.springframework.stereotype.Service", "values" => %{}}
           ]

    greeting = Enum.find(c.fields, &(&1.name == "greeting"))

    assert greeting.annotations == [
             %{
               "type" => "org.springframework.beans.factory.annotation.Value",
               "values" => %{"value" => "${sample.greeting}"}
             }
           ]

    welcome = Enum.find(c.methods, &(&1.name == "welcome"))

    assert {"org.sdm.sample.owner.OwnerRepository", "findById", "(J)Ljava/util/Optional;"} in welcome.calls

    # The lambda body is reached through invokedynamic.
    assert Enum.any?(welcome.calls, fn {_, name, _} ->
             String.starts_with?(name, "lambda$welcome$")
           end)

    assert "org.sdm.greeting.Greeter" in c.references

    # `repository.findById(id).map(o -> …).orElse("")`, in this order.
    assert [
             {"org.sdm.sample.owner.OwnerRepository", "findById", "(J)Ljava/util/Optional;"},
             {_, "lambda$welcome$" <> _, _},
             {"java.util.Optional", "map", _},
             {"java.util.Optional", "orElse", _}
           ] = welcome.call_order

    assert Enum.sort(welcome.call_order) == welcome.calls

    # How each call is invoked: the lambda body, a private instance method,
    # is behind a method handle of kind REF_invokeVirtual.
    assert [
             {{"org.sdm.sample.owner.OwnerRepository", "findById", _}, :virtual},
             {{_, "lambda$welcome$" <> _, _}, :virtual},
             {{"java.util.Optional", "map", _}, :virtual},
             {{"java.util.Optional", "orElse", _}, :virtual}
           ] = welcome.invocations

    constructor = Enum.find(c.methods, &(&1.name == "<init>"))
    assert {{"java.lang.Object", "<init>", "()V"}, :special} in constructor.invocations

    # The same entries in bytecode order, with lambda targets marked.
    assert [
             {:call, {"org.sdm.sample.owner.OwnerRepository", "findById", _}},
             {:lambda, {_, "lambda$welcome$" <> _, _}},
             {:call, {"java.util.Optional", "map", _}},
             {:string, ""},
             {:call, {"java.util.Optional", "orElse", _}}
           ] = welcome.sequence

    # The lambda implements java.util.function.Function.apply(Object).
    assert [
             {{"org.sdm.sample.owner.OwnerService", "lambda$welcome$" <> _, _},
              {"java.util.function.Function", "apply", "(Ljava/lang/Object;)Ljava/lang/Object;"}}
           ] = welcome.lambdas

    assert constructor.lambdas == []
  end

  test "reads enum constants, arrays and parameter annotations" do
    {:ok, api} = ClassFile.parse(class_bytes("org.sdm.sample.owner.OwnerApi"))
    ping = Enum.find(api.methods, &(&1.name == "ping"))

    assert [
             %{
               "values" => %{
                 "method" => [
                   %{
                     "enum" => "org.springframework.web.bind.annotation.RequestMethod",
                     "constant" => "GET"
                   }
                 ]
               }
             }
           ] =
             ping.annotations

    assert ping.strings == ["pong"]

    {:ok, controller} = ClassFile.parse(class_bytes("org.sdm.sample.owner.OwnerController"))
    show = Enum.find(controller.methods, &(&1.name == "show"))

    assert show.parameter_annotations == [
             [
               %{
                 "type" => "org.springframework.web.bind.annotation.PathVariable",
                 "values" => %{"value" => "id"}
               }
             ]
           ]

    assert show.strings == ["owners/details"]
  end

  test "recognizes records and enums" do
    assert {:ok, %{kind: "record"}} = ClassFile.parse(class_bytes("org.sdm.sample.owner.Owner"))

    assert {:ok, %{kind: "enum"}} =
             ClassFile.parse(class_bytes("org.sdm.sample.owner.Owner$Status"))
  end

  test "finds plain getters and setters by their bytecode" do
    {:ok, props} = ClassFile.parse(class_bytes("org.sdm.sample.SampleProperties"))
    by_name = Map.new(props.methods, &{&1.name, &1.property})
    assert by_name["getPageSize"] == {:read, "pageSize"}
    assert by_name["setPageSize"] == {:write, "pageSize"}
    assert by_name["<init>"] == nil

    # The accessors of a record's components are getters, too.
    {:ok, owner} = ClassFile.parse(class_bytes("org.sdm.sample.owner.Owner"))
    by_name = Map.new(owner.methods, &{&1.name, &1.property})
    assert by_name["name"] == {:read, "name"}
    assert by_name["id"] == {:read, "id"}
    assert by_name["toString"] == nil
  end

  test "takes only a whole body of one field access of the own class as an accessor" do
    aload0 = 0x2A
    getfield = 0xB4
    putfield = 0xB5

    {:ok, c} =
      ClassFile.parse(
        synthetic_class([
          # int getF() { return f; }
          {"getF", "()I", 0x0001, <<aload0, getfield, 8::16, 0xAC>>},
          # void setF(int v) { f = v; }
          {"setF", "(I)V", 0x0001, <<aload0, 0x1B, putfield, 8::16, 0xB1>>},
          # String label() { return s; }
          {"label", "()Ljava/lang/String;", 0x0001, <<aload0, getfield, 16::16, 0xB0>>},
          # int total() { return f + 1; }: computes, no accessor.
          {"total", "()I", 0x0001, <<aload0, getfield, 8::16, 0x04, 0x60, 0xAC>>},
          # int other() { return other.f; }: a field of another class.
          {"other", "()I", 0x0001, <<aload0, getfield, 12::16, 0xAC>>},
          # static int getG() { … }: static methods are no accessors.
          {"getG", "()I", 0x0009, <<aload0, getfield, 8::16, 0xAC>>},
          # long getL() { return f; }: the types do not match.
          {"getL", "()J", 0x0001, <<aload0, getfield, 8::16, 0xAD>>},
          # void setTwice(int v) { f = v; f = v; }
          {"setTwice", "(I)V", 0x0001,
           <<aload0, 0x1B, putfield, 8::16, aload0, 0x1B, putfield, 8::16, 0xB1>>}
        ])
      )

    assert Map.new(c.methods, &{&1.name, &1.property}) == %{
             "getF" => {:read, "f"},
             "setF" => {:write, "f"},
             "label" => {:read, "s"},
             "total" => nil,
             "other" => nil,
             "getG" => nil,
             "getL" => nil,
             "setTwice" => nil
           }
  end

  test "reads the generic super class and interfaces from the class signature" do
    signature =
      "<T:Ljava/lang/Object;>Lcom/x/Base<TT;>;" <>
        "Lorg/springframework/data/repository/CrudRepository<Lcom/x/Owner;Ljava/lang/Long;>;"

    {:ok, c} = ClassFile.parse(synthetic_class([], [{"Signature", signature}]))

    assert c.signature == %{
             super: "com.x.Base<T>",
             interfaces: [
               "org.springframework.data.repository.CrudRepository<com.x.Owner, java.lang.Long>"
             ]
           }

    # A broken signature is left out; the class is still read.
    {:ok, c} = ClassFile.parse(synthetic_class([], [{"Signature", "Lcom/x/Base<"}]))
    assert c.signature == nil

    {:ok, c} = ClassFile.parse(synthetic_class([]))
    assert c.signature == nil
  end

  test "the strings of a call's statement start after the last call that returns nothing" do
    send = {"org.springframework.kafka.core.KafkaTemplate", "send", "(Ljava/lang/String;)V"}

    method = %{
      sequence: [
        {:string, "log"},
        {:call, {"org.slf4j.Logger", "info", "(Ljava/lang/String;)V"}},
        {:string, "topic"},
        {:string, "x"},
        {:call, {"com.x.Event", "<init>", "(Ljava/lang/String;)V"}},
        {:call, {"java.lang.Long", "toString", "(J)Ljava/lang/String;"}},
        {:string, "data"},
        {:call, send}
      ]
    }

    assert [
             %{
               strings: ["data"],
               statement: [{:string, "topic"}, {:string, "x"}, {:string, "data"}]
             }
           ] =
             ClassFile.call_sites(method, [
               {"org.springframework.kafka.core.KafkaTemplate", "send"}
             ])
  end

  test "pairs calls with the string constants before them" do
    send = {"org.springframework.kafka.core.KafkaTemplate", "send", "(Ljava/lang/String;)V"}
    other = {"com.x.Mapper", "json", "()Ljava/lang/String;"}
    targets = [{"org.springframework.kafka.core.KafkaTemplate", "send"}]

    method = %{
      sequence: [
        {:string, "a"},
        {:call, send},
        {:string, "log"},
        {:call, other},
        {:string, "b"},
        {:string, "c"},
        {:lambda, other},
        {:call, send},
        {:call, send},
        {:string, "d"},
        {:call, other},
        {:call, send},
        {:field,
         {"org.springframework.http.HttpMethod", "GET", "Lorg/springframework/http/HttpMethod;"}},
        {:string, "e"},
        {:call, send}
      ]
    }

    get = {"org.springframework.http.HttpMethod", "GET", "Lorg/springframework/http/HttpMethod;"}

    assert ClassFile.call_sites(method, targets) == [
             %{
               call: send,
               occurrence: 0,
               strings: ["a"],
               fields: [],
               statement: [{:string, "a"}],
               heuristic: false
             },
             %{
               call: send,
               occurrence: 1,
               strings: ["b", "c"],
               fields: [],
               statement: [{:string, "log"}, {:string, "b"}, {:string, "c"}],
               heuristic: false
             },
             %{
               call: send,
               occurrence: 2,
               strings: [],
               fields: [],
               statement: [],
               heuristic: false
             },
             %{
               call: send,
               occurrence: 3,
               strings: ["d"],
               fields: [],
               statement: [{:string, "d"}],
               heuristic: true
             },
             %{
               call: send,
               occurrence: 4,
               strings: ["e"],
               fields: [get],
               statement: [{:field, get}, {:string, "e"}],
               heuristic: false
             }
           ]

    assert ClassFile.call_sites(method, []) == []
  end

  # A class file of class T with the given methods: {name, descriptor,
  # access flags, code}, and class attributes {name, UTF-8 constant}.
  # Constant 8 is T.f (int), 12 is Other.f (int), 16 is T.s (String).
  defp synthetic_class(methods, class_attrs \\ []) do
    utf8 = fn text -> <<1, byte_size(text)::16, text::binary>> end

    fixed = [
      utf8.("T"),
      <<7, 1::16>>,
      utf8.("java/lang/Object"),
      <<7, 3::16>>,
      utf8.("f"),
      utf8.("I"),
      <<12, 5::16, 6::16>>,
      <<9, 2::16, 7::16>>,
      utf8.("Code"),
      utf8.("Other"),
      <<7, 10::16>>,
      <<9, 11::16, 7::16>>,
      utf8.("s"),
      utf8.("Ljava/lang/String;"),
      <<12, 13::16, 14::16>>,
      <<9, 2::16, 15::16>>
    ]

    names =
      Enum.flat_map(methods, fn {name, descriptor, _, _} -> [utf8.(name), utf8.(descriptor)] end)

    attr_base = length(fixed) + length(names) + 1

    attr_constants =
      Enum.flat_map(class_attrs, fn {name, value} -> [utf8.(name), utf8.(value)] end)

    attrs =
      class_attrs
      |> Enum.with_index()
      |> Enum.map(fn {_, i} -> <<attr_base + 2 * i::16, 2::32, attr_base + 2 * i + 1::16>> end)

    pool = fixed ++ names ++ attr_constants

    members =
      methods
      |> Enum.with_index()
      |> Enum.map(fn {{_, _, access, code}, i} ->
        # The code, or the code and its exception table.
        {code, table} = if is_tuple(code), do: code, else: {code, []}
        table = for {s, e, h, t} <- table, into: <<>>, do: <<s::16, e::16, h::16, t::16>>

        attr =
          <<2::16, 2::16, byte_size(code)::32, code::binary, div(byte_size(table), 8)::16,
            table::binary, 0::16>>

        n = length(fixed) + 1 + 2 * i
        <<access::16, n::16, n + 1::16, 1::16, 9::16, byte_size(attr)::32, attr::binary>>
      end)

    <<0xCAFEBABE::32, 0::16, 61::16, length(pool) + 1::16>> <>
      IO.iodata_to_binary(pool) <>
      <<0x0021::16, 2::16, 4::16, 0::16, 0::16, length(methods)::16>> <>
      IO.iodata_to_binary(members) <> <<length(attrs)::16>> <> IO.iodata_to_binary(attrs)
  end

  describe "control flow" do
    test "is built only when asked for" do
      class = synthetic_class([{"m", "()V", 0x0001, <<0xB1>>}])
      {:ok, %{methods: [m]}} = ClassFile.parse(class)
      assert m.control_flow == nil
      {:ok, %{methods: [m]}} = ClassFile.parse(class, control_flow: true)

      assert m.control_flow["nodes"] == [
               %{"kind" => "initial"},
               %{"kind" => "return"},
               %{"kind" => "final"}
             ]
    end

    test "rejects jumps and exception ranges that miss the instructions" do
      bad = [
        # goto beyond the code
        <<0xA7, 0x00, 0x10, 0xB1>>,
        # goto into the middle of an instruction
        <<0xA7, 0x00, 0x04, 0x11, 0x00, 0x01, 0xB1>>,
        # tableswitch to a target before the code
        <<0xAA, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0x00, 0::32, 0::32, 0xB1>>,
        # an exception range past the end of the code
        {<<0x00, 0xB1>>, [{0, 9, 1, 0}]},
        # a handler in the middle of nowhere
        {<<0x00, 0xB1>>, [{0, 1, 7, 0}]},
        # an empty exception range
        {<<0x00, 0xB1>>, [{1, 1, 1, 0}]}
      ]

      for code <- bad do
        assert {:error, _} =
                 ClassFile.parse(synthetic_class([{"m", "()V", 0x0001, code}]),
                   control_flow: true
                 ),
               "accepted #{inspect(code)}"
      end
    end

    test "keeps an endless loop of arithmetic as a merge that loops" do
      # iinc 1 1; goto 0
      code = <<0x84, 1, 1, 0xA7, 0xFF, 0xFD>>

      {:ok, %{methods: [m]}} =
        ClassFile.parse(synthetic_class([{"m", "()V", 0x0001, code}]), control_flow: true)

      assert m.control_flow["nodes"] == [
               %{"kind" => "initial"},
               %{"kind" => "merge"},
               %{"kind" => "final"}
             ]

      assert m.control_flow["edges"] == [%{"from" => 0, "to" => 1}, %{"from" => 1, "to" => 1}]
    end
  end

  # A module-info.class with the given Module attribute; the constant pool
  # holds the names that `module_attribute/0` refers to.
  defp module_class(attribute) do
    utf8 = fn s -> <<1, byte_size(s)::16, s::binary>> end

    pool =
      utf8.("module-info") <>
        <<7, 1::16>> <>
        utf8.("Module") <>
        utf8.("org.sdm.lib") <>
        <<19, 4::16>> <>
        utf8.("java.logging") <>
        <<19, 6::16>> <>
        utf8.("org/sdm/lib") <>
        <<20, 8::16>> <>
        utf8.("org/sdm/lib/spi") <>
        <<20, 10::16>> <> utf8.("org.sdm.app") <> <<19, 12::16>>

    <<0xCAFEBABE::32, 0::16, 61::16, 14::16>> <>
      pool <>
      <<0x8000::16, 2::16, 0::16, 0::16, 0::16, 0::16, 1::16, 3::16, byte_size(attribute)::32>> <>
      attribute
  end

  # Module org.sdm.lib, requiring java.logging, exporting org.sdm.lib to
  # all modules and org.sdm.lib.spi to org.sdm.app, with no opens, uses or
  # provides.
  defp module_attribute do
    <<5::16, 0::16, 0::16, 1::16, 7::16, 0::16, 0::16, 2::16, 9::16, 0::16, 0::16, 11::16, 0::16,
      1::16, 13::16, 0::16, 0::16, 0::16>>
  end

  test "reads the module descriptor of a module-info.class" do
    assert {:ok, c} = ClassFile.parse(module_class(module_attribute()))
    assert c.kind == "module"

    assert c.module == %{
             name: "org.sdm.lib",
             requires: ["java.logging"],
             exports: [
               %{package: "org.sdm.lib", to: []},
               %{package: "org.sdm.lib.spi", to: ["org.sdm.app"]}
             ]
           }

    {:ok, other} = ClassFile.parse(class_bytes("org.sdm.sample.owner.OwnerService"))
    assert other.module == nil
  end

  test "reports broken module descriptors" do
    attribute = module_attribute()

    for size <- [4, 10, 20, byte_size(attribute) - 8] do
      assert {:error, _} = ClassFile.parse(module_class(binary_part(attribute, 0, size)))
    end

    # An export that names a module where a package belongs.
    wrong = binary_part(attribute, 0, 16) <> <<5::16>> <> binary_part(attribute, 18, 18)
    assert {:error, :invalid_constant_reference} = ClassFile.parse(module_class(wrong))
  end

  test "rejects a class named like an array" do
    # The property below found it: `[` in place of the first letter of
    # module-info made a class without a name.
    bytes = module_class(module_attribute())
    damaged = binary_part(bytes, 0, 13) <> "[" <> binary_part(bytes, 14, byte_size(bytes) - 14)
    assert {:error, :invalid_constant_reference} = ClassFile.parse(damaged)
  end

  property "never raises on damaged module descriptors" do
    bytes = module_class(module_attribute())

    check all(
            pos <- integer(8..(byte_size(bytes) - 1)),
            byte <- integer(0..255),
            cut <- boolean(),
            max_runs: 300
          ) do
      damaged =
        binary_part(bytes, 0, pos) <>
          <<byte>> <> binary_part(bytes, pos + 1, byte_size(bytes) - pos - 1)

      damaged = if cut, do: binary_part(damaged, 0, pos), else: damaged

      case ClassFile.parse(damaged) do
        {:ok, %{name: name}} -> assert is_binary(name)
        {:error, reason} -> assert is_atom(reason)
      end
    end
  end

  test "decodes modified UTF-8 surrogate pairs and rejects broken ones" do
    # U+1F600 as two 3-byte surrogates.
    assert ModifiedUtf8.decode(<<0xED, 0xA0, 0xBD, 0xED, 0xB8, 0x80>>) == {:ok, "😀"}
    assert ModifiedUtf8.decode(<<0xED, 0xA0, 0xBD>>) == {:error, :invalid_modified_utf8}
    assert ModifiedUtf8.decode(<<0>>) == {:error, :invalid_modified_utf8}
  end

  test "reports malformed class files" do
    bytes = class_bytes("org.sdm.sample.owner.OwnerService")
    assert {:error, :not_a_class_file} = ClassFile.parse("nope")
    assert {:error, _} = ClassFile.parse(binary_part(bytes, 0, 100))
    assert {:error, _} = ClassFile.parse(bytes <> "x")
  end

  property "never raises on damaged class files" do
    bytes = class_bytes("org.sdm.sample.owner.OwnerApi")

    check all(
            pos <- integer(8..(byte_size(bytes) - 1)),
            byte <- integer(0..255),
            cut <- boolean(),
            max_runs: 500
          ) do
      damaged =
        binary_part(bytes, 0, pos) <>
          <<byte>> <> binary_part(bytes, pos + 1, byte_size(bytes) - pos - 1)

      damaged = if cut, do: binary_part(damaged, 0, pos), else: damaged

      case ClassFile.parse(damaged) do
        {:ok, %{name: name}} -> assert is_binary(name)
        {:error, reason} -> assert is_atom(reason)
      end
    end
  end
end
