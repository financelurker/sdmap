# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJavaArchive.AddressesTest do
  use ExUnit.Case, async: true

  alias SdmJavaArchive.{Addresses, ClassFile, Zip}

  doctest Addresses

  # Classes built by javac from test/fixtures/addresses (build.sh); Inline
  # is compiled with -XDstringConcat=inline (StringBuilder, as for Java 8).
  @jar Path.expand("fixtures/addresses/addresses.jar", __DIR__)
  @exporter "org.sdm.addresses.Exporter"
  @files "java.nio.file.Files"
  @targets [
    {@files, "writeString"},
    {@files, "readAllLines"},
    {@files, "delete"},
    {@files, "exists"},
    {@exporter, "use"},
    {@exporter, "parameter"}
  ]

  defp class(name) do
    jar = File.read!(@jar)
    {:ok, entries, _} = Zip.entries(jar)
    entry = Enum.find(entries, &(&1.name == "org/sdm/addresses/" <> name <> ".class"))
    {:ok, bytes} = Zip.read(jar, entry)
    {:ok, class} = ClassFile.parse(bytes, addresses: @targets)
    class
  end

  defp sites(class, method), do: Enum.find(class(class).methods, &(&1.name == method)).addresses
  defp first(class, method), do: sites(class, method) |> hd() |> Map.fetch!(:arguments) |> hd()

  defp text(t), do: {:text, t}
  defp field(name, type), do: {:field, {@exporter, name, type}}

  test "reads concatenation by invokedynamic and by StringBuilder alike" do
    assert first("Exporter", "concat") == [text("/out/orders/"), {:parameter, 0}, text(".csv")]
    assert first("Exporter", "builder") == [text("/out/orders/"), {:parameter, 0}, text(".csv")]
    assert first("Inline", "concat") == [text("/orders/"), {:parameter, 0}, text("/items")]
  end

  test "keeps fields as parts, with both kinds of concatenation" do
    rest = [text("/orders/"), {:parameter, 0}]
    assert first("Exporter", "field") == [field("prefix", "Ljava/lang/String;") | rest]

    assert first("Inline", "field") ==
             [{:field, {"org.sdm.addresses.Inline", "prefix", "Ljava/lang/String;"}} | rest]
  end

  test "a format specifier is a value it cannot know, whatever the arguments" do
    assert first("Exporter", "format") == [
             text("/in/"),
             :unknown,
             text("/orders_"),
             :unknown,
             text(".csv")
           ]
  end

  test "joins path parts with one slash" do
    assert first("Exporter", "parts") ==
             [text("/data/"), {:parameter, 0}, text("/orders/"), {:parameter, 1}]

    assert first("Exporter", "resolve") ==
             [
               field("dir", "Ljava/nio/file/Path;"),
               text("/archive/"),
               {:parameter, 0},
               text(".csv")
             ]

    assert first("Exporter", "file") == [text("/tmp/export/"), {:parameter, 0}, text(".txt")]
    assert first("Exporter", "local") == [text("/out/"), {:parameter, 0}, text("/data.json")]
  end

  test "follows URIs and UriComponentsBuilder" do
    assert first("Exporter", "uri") == [text("http://shop/orders/"), {:parameter, 0}]
    assert first("Exporter", "uriBuilder") == [text("/orders/"), :unknown, text("/items")]
  end

  test "a parameter stays a parameter, and a value it cannot follow is unknown" do
    assert first("Exporter", "parameter") == [{:parameter, 0}]
    assert first("Exporter", "unknown") == [:unknown]
  end

  test "gives each site its call, occurrence and every argument" do
    assert [
             %{
               call: {@files, "writeString", _},
               occurrence: 0,
               arguments: [_path, [{:text, "x"}], nil]
             }
           ] =
             sites("Exporter", "concat")

    assert [%{call: {@exporter, "parameter", "(Ljava/nio/file/Path;)V"}}] =
             sites("Exporter", "caller")
  end

  test "without the option, methods have no addresses" do
    jar = File.read!(@jar)
    {:ok, entries, _} = Zip.entries(jar)
    entry = Enum.find(entries, &(&1.name == "org/sdm/addresses/Exporter.class"))
    {:ok, bytes} = Zip.read(jar, entry)
    {:ok, class} = ClassFile.parse(bytes)
    assert Enum.all?(class.methods, &(&1.addresses == []))
  end

  describe "scan/4" do
    @use {@exporter, "use", "(Ljava/lang/Object;)V"}
    @targets_set MapSet.new([{@exporter, "use"}])

    defp scan(instructions, descriptor \\ "()V"),
      do: Addresses.scan(instructions, @targets_set, descriptor, true)

    test "an instruction it does not model forgets the stack" do
      assert [%{arguments: [[:unknown]]}] =
               scan([{:string, "/a"}, :other, {:invoke, @use, :static}])
    end

    test "fills varargs arrays by index" do
      of =
        {"java.nio.file.Path", "of",
         "(Ljava/lang/String;[Ljava/lang/String;)Ljava/nio/file/Path;"}

      instructions = [
        {:string, "/a"},
        {:int, 2},
        :new_array,
        :dup,
        {:int, 0},
        {:string, "b"},
        :array_store,
        :dup,
        {:int, 1},
        {:load, 0},
        :array_store,
        {:invoke, of, :static},
        {:invoke, @use, :static}
      ]

      assert [%{arguments: [[{:text, "/a/b/"}, {:parameter, 0}]]}] =
               scan(instructions, "(Ljava/lang/String;)V")
    end

    test "gives the receiver of an instance call, not of a static call or a constructor" do
      delete = {"java.io.File", "delete", "()Z"}
      targets = MapSet.new([{"java.io.File", "delete"}, {"java.io.File", "<init>"}])
      init = {"java.io.File", "<init>", "(Ljava/lang/String;)V"}

      instructions = [
        {:new, "java.io.File"},
        :dup,
        {:string, "/out/"},
        {:load, 0},
        {:concat, "\u0001\u0001", [], "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"},
        {:invoke, init, :special},
        {:invoke, delete, :virtual}
      ]

      assert [
               %{call: ^init, receiver: nil, arguments: [[{:text, "/out/"}, {:parameter, 0}]]},
               %{call: ^delete, receiver: [{:text, "/out/"}, {:parameter, 0}], arguments: []}
             ] = Addresses.scan(instructions, targets, "(Ljava/lang/String;)V", true)

      assert [%{receiver: nil}] = scan([{:string, "/a"}, {:invoke, @use, :static}])
    end

    test "joins the parts of Commons IO's FileUtils.getFile, with or without a parent" do
      get = fn descriptor -> {"org.apache.commons.io.FileUtils", "getFile", descriptor} end

      # An array of two parts: a constant and the parameter.
      array = [
        {:int, 2},
        :new_array,
        :dup,
        {:int, 0},
        {:string, "invoices"},
        :array_store,
        :dup,
        {:int, 1},
        {:load, 0},
        :array_store
      ]

      plain = array ++ [{:invoke, get.("([Ljava/lang/String;)Ljava/io/File;"), :static}]

      with_parent =
        [{:string, "/data"}] ++
          array ++
          [{:invoke, get.("(Ljava/io/File;[Ljava/lang/String;)Ljava/io/File;"), :static}]

      assert [%{arguments: [[{:text, "invoices/"}, {:parameter, 0}]]}] =
               scan(plain ++ [{:invoke, @use, :static}], "(Ljava/lang/String;)V")

      assert [%{arguments: [[{:text, "/data/invoices/"}, {:parameter, 0}]]}] =
               scan(with_parent ++ [{:invoke, @use, :static}], "(Ljava/lang/String;)V")
    end

    test "keeps at most one site per call within the cap, in order" do
      instructions = for t <- ~w(a b), i <- [{:string, t}, {:invoke, @use, :static}], do: i

      assert [
               %{occurrence: 0, arguments: [[{:text, "a"}]]},
               %{occurrence: 1, arguments: [[{:text, "b"}]]}
             ] =
               scan(instructions)
    end
  end

  describe "trace/4" do
    test "stops at the depth and turns what is left into unknown" do
      callers = fn
        :a, 0 -> [{:b, [{:text, "/x/"}, {:parameter, 0}]}]
        :b, 0 -> [{:c, [{:text, "y"}]}]
      end

      assert Addresses.trace(:a, [{:parameter, 0}], callers, 2) == [[{:text, "/x/y"}]]
      assert Addresses.trace(:a, [{:parameter, 0}], callers, 1) == [[{:text, "/x/"}, :unknown]]
      assert Addresses.trace(:a, [{:parameter, 0}], callers, 0) == [[:unknown]]
    end

    test "gives one value per caller, sorted, and stops at cycles" do
      callers = fn
        :a, 0 -> [{:b, [{:text, "/b"}]}, {:c, [{:text, "/a"}]}, {:a, [{:parameter, 0}]}]
      end

      assert Addresses.trace(:a, [{:parameter, 0}, {:text, "/z"}], callers) ==
               [[{:text, "/a/z"}], [{:text, "/b/z"}]]
    end

    test "the default depth is 3" do
      assert Addresses.default_trace_depth() == 3
    end
  end
end
