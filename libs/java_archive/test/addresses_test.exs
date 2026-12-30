# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.AddressesTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.{Addresses, ClassFile, Zip}

  doctest Addresses

  # Classes built by javac from test/fixtures/addresses (build.sh); Inline
  # is compiled with -XDstringConcat=inline (StringBuilder, as for Java 8).
  @jar Path.expand("fixtures/addresses/addresses.jar", __DIR__)
  @exporter "io.sdmap.addresses.Exporter"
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
    entry = Enum.find(entries, &(&1.name == "io/sdmap/addresses/" <> name <> ".class"))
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
             [{:field, {"io.sdmap.addresses.Inline", "prefix", "Ljava/lang/String;"}} | rest]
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
    entry = Enum.find(entries, &(&1.name == "io/sdmap/addresses/Exporter.class"))
    {:ok, bytes} = Zip.read(jar, entry)
    {:ok, class} = ClassFile.parse(bytes)
    assert Enum.all?(class.methods, &(&1.addresses == []))
  end

  describe "scan/4" do
    @use {@exporter, "use", "(Ljava/lang/Object;)V"}
    @targets_set MapSet.new([{@exporter, "use"}])

    defp scan(instructions, descriptor \\ "()V"),
      do: Addresses.scan(instructions, @targets_set, descriptor, true)

    test "a class constant is a detail, and its name a text" do
      get_name = {"java.lang.Class", "getName", "()Ljava/lang/String;"}

      assert [%{arguments: [[:unknown]], details: [{:class, "com.x.A"}]}] =
               scan([{:class, "com.x.A"}, {:invoke, @use, :static}])

      assert [%{arguments: [[{:text, "com.x.A"}]]}] =
               scan([
                 {:class, "com.x.A"},
                 {:invoke, get_name, :virtual},
                 {:invoke, @use, :static}
               ])
    end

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

    test "details the integers, arrays and created objects among the arguments" do
      registration = "org.springframework.web.servlet.config.annotation.InterceptorRegistration"

      add =
        {"org.springframework.web.servlet.config.annotation.InterceptorRegistry",
         "addInterceptor",
         "(Lorg/springframework/web/servlet/HandlerInterceptor;)L#{registration};"}

      patterns = {registration, "addPathPatterns", "([Ljava/lang/String;)L#{registration};"}
      order = {registration, "order", "(I)L#{registration};"}
      init = {"com.x.AuthInterceptor", "<init>", "()V"}
      targets = MapSet.new(for {c, n, _} <- [add, patterns, order], do: {c, n})

      instructions = [
        {:load, 1},
        {:new, "com.x.AuthInterceptor"},
        :dup,
        {:invoke, init, :special},
        {:invoke, add, :virtual},
        {:int, 1},
        :new_array,
        :dup,
        {:int, 0},
        {:string, "/admin/**"},
        :array_store,
        {:invoke, patterns, :virtual},
        {:int, 5},
        {:invoke, order, :virtual},
        :pop
      ]

      assert [
               %{call: ^add, details: [{:object, "com.x.AuthInterceptor"}]},
               %{
                 call: ^patterns,
                 arguments: [nil],
                 details: [{:array, [[{:text, "/admin/**"}]]}]
               },
               %{call: ^order, arguments: [nil], details: [{:int, 5}]}
             ] =
               Addresses.scan(
                 instructions,
                 targets,
                 "(Lorg/springframework/web/servlet/config/annotation/InterceptorRegistry;)V",
                 false
               )
    end

    test "details the objects that an array argument holds" do
      builder = "org.springframework.boot.web.client.RestTemplateBuilder"
      interceptor = "org.springframework.http.client.ClientHttpRequestInterceptor"
      add = {builder, "additionalInterceptors", "([L#{interceptor};)L#{builder};"}

      instructions = [
        {:load, 1},
        {:int, 2},
        :new_array,
        :dup,
        {:int, 0},
        {:load, 2},
        :array_store,
        :dup,
        {:int, 1},
        {:new, "com.x.AuthInterceptor"},
        :dup,
        {:invoke, {"com.x.AuthInterceptor", "<init>", "()V"}, :special},
        :array_store,
        {:invoke, add, :virtual}
      ]

      assert [%{call: ^add, elements: [[nil, {:object, "com.x.AuthInterceptor"}]]}] =
               Addresses.scan(
                 instructions,
                 MapSet.new([{builder, "additionalInterceptors"}]),
                 "(L#{builder};Lcom/x/Tracing;)Lorg/springframework/web/client/RestTemplate;",
                 false
               )

      assert [%{elements: [nil]}] = scan([{:string, "/a"}, {:invoke, @use, :static}])
    end

    test "a list of objects is an array, and a getter of a list a property" do
      template = "org.springframework.web.client.RestTemplate"
      set = {template, "setInterceptors", "(Ljava/util/List;)V"}
      get = {template, "getInterceptors", "()Ljava/util/List;"}
      add = {"java.util.List", "add", "(Ljava/lang/Object;)Z"}
      of = {"java.util.List", "of", "(Ljava/lang/Object;)Ljava/util/List;"}
      init = {"com.x.AuthInterceptor", "<init>", "()V"}

      instructions = [
        {:load, 1},
        {:new, "com.x.AuthInterceptor"},
        :dup,
        {:invoke, init, :special},
        {:invoke, of, :static},
        {:invoke, set, :virtual},
        {:load, 1},
        {:invoke, get, :virtual},
        {:load, 2},
        {:invoke, add, :interface},
        :pop
      ]

      targets = MapSet.new([{template, "setInterceptors"}, {"java.util.List", "add"}])

      assert [
               %{call: ^set, elements: [[{:object, "com.x.AuthInterceptor"}]]},
               %{
                 call: ^add,
                 receiver: [{:property, {^template, "interceptors", "()Ljava/util/List;"}}]
               }
             ] = Addresses.scan(instructions, targets, "(L#{template};Lcom/x/Tracing;)V", false)
    end

    test "a set or list made of its arguments is an array" do
      subscribe =
        {"org.apache.kafka.clients.consumer.Consumer", "subscribe", "(Ljava/util/Collection;)V"}

      for {class, name, type} <- [
            {"java.util.Set", "of", "Set"},
            {"java.util.Collections", "singleton", "Set"},
            {"java.util.Collections", "singletonList", "List"}
          ] do
        made = {class, name, "(Ljava/lang/Object;)Ljava/util/#{type};"}

        instructions = [
          {:load, 1},
          {:string, "orders"},
          {:invoke, made, :static},
          {:invoke, subscribe, :interface}
        ]

        assert [%{details: [{:array, [[{:text, "orders"}]]}]}] =
                 Addresses.scan(
                   instructions,
                   MapSet.new([Tuple.delete_at(subscribe, 2)]),
                   "(L#{elem(subscribe, 0)};)V",
                   false
                 )
      end
    end

    test "gives an instance field as the receiver, also through a local variable" do
      template = "org.springframework.web.client.RestTemplate"
      get = {template, "getForObject", "(Ljava/lang/String;)Ljava/lang/Object;"}
      field = {"com.x.Shop", "rest", "L#{String.replace(template, ".", "/")};"}

      instructions = [
        {:load, 0},
        {:get, field, :instance},
        {:store, 1},
        {:load, 1},
        {:string, "/a"},
        {:invoke, get, :virtual}
      ]

      assert [%{call: ^get, receiver: [{:field, ^field}]}] =
               Addresses.scan(
                 instructions,
                 MapSet.new([{template, "getForObject"}]),
                 "()V",
                 false
               )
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

    test "gives Kafka's records and Spring's messages the topic they name" do
      object = "Ljava/lang/Object;"
      string = "Ljava/lang/String;"
      map = "Ljava/util/Map;"
      support = "org.springframework.messaging.support."
      builder = support <> "MessageBuilder"
      built = "Lorg/springframework/messaging/support/MessageBuilder;"
      topic = {:string, "kafka_topic"}

      with_payload =
        [{:string, "p"}, {:invoke, {builder, "withPayload", "(#{object})#{built}"}, :static}]

      header = fn name, key, value ->
        [key, value, {:invoke, {builder, name, "(#{string}#{object})#{built}"}, :virtual}]
      end

      copy = [{:invoke, {builder, "copyHeaders", "(#{map})#{built}"}, :virtual}]

      build =
        {:invoke, {builder, "build", "()Lorg/springframework/messaging/Message;"}, :virtual}

      of = {:invoke, {"java.util.Map", "of", "(#{object}#{object})#{map}"}, :static}
      put = {:invoke, {"java.util.Map", "put", "(#{object}#{object})#{object}"}, :interface}

      new = fn class, descriptor, args ->
        [{:new, class}, :dup] ++ args ++ [{:invoke, {class, "<init>", descriptor}, :special}]
      end

      message = &new.(support <> "GenericMessage", "(#{object}#{map})V", [{:string, "p"} | &1])
      hash_map = new.("java.util.HashMap", "()V", []) ++ [{:store, 1}]
      entry = fn key, value -> [{:load, 1}, key, value, put, :pop] end

      used = fn code ->
        assert [%{arguments: [value]}] =
                 scan(code ++ [{:invoke, @use, :static}], "(#{string})V")

        value
      end

      a = {:string, "a"}
      b = {:string, "b"}

      record =
        new.(
          "org.apache.kafka.clients.producer.ProducerRecord",
          "(#{string}#{object})V",
          [{:load, 0}, {:string, "p"}]
        )

      partition =
        new.("org.apache.kafka.common.TopicPartition", "(#{string}I)V", [a, {:int, 0}])

      assert used.(record) == [{:parameter, 0}]
      assert used.(partition) == [{:text, "a"}]
      assert used.(with_payload ++ [build]) == []
      assert used.(with_payload ++ header.("setHeader", b, a) ++ [build]) == []
      assert used.(with_payload ++ header.("setHeader", topic, a) ++ [build]) == [{:text, "a"}]
      assert used.(with_payload ++ header.("setHeader", :push, a) ++ [build]) == [:unknown]

      assert used.(
               with_payload ++
                 header.("setHeader", topic, a) ++
                 header.("setHeaderIfAbsent", topic, b) ++
                 header.("setHeader", b, b) ++ [build]
             ) == [{:text, "a"}]

      assert used.(with_payload ++ [topic, a, of] ++ copy ++ [build]) == [{:text, "a"}]
      assert used.(with_payload ++ [{:load, 0}] ++ copy ++ [build]) == [:unknown]

      assert used.(message.([topic, a, of])) == [{:text, "a"}]
      assert used.(message.([b, a, of])) == []
      assert used.(message.([{:load, 0}])) == [:unknown]

      assert used.(hash_map ++ entry.(b, b) ++ entry.(topic, a) ++ message.([{:load, 1}])) ==
               [{:text, "a"}]

      assert used.(hash_map ++ entry.(topic, a) ++ entry.(:push, b) ++ message.([{:load, 1}])) ==
               [:unknown]

      # Other code that gets the map or the builder may set the topic.
      fill = &{:invoke, {"com.x.Headers", "fill", "(#{&1})V"}, :static}

      assert used.(hash_map ++ [{:load, 1}, fill.(map)] ++ message.([{:load, 1}])) == [:unknown]

      assert used.(with_payload ++ [{:store, 1}, {:load, 1}, fill.(built), {:load, 1}, build]) ==
               [:unknown]
    end

    test "gives Spring's resources their location, with the prefix Spring gives it" do
      new = fn class, descriptor, arg ->
        [
          {:new, class},
          :dup,
          arg,
          {:invoke, {class, "<init>", descriptor}, :special},
          {:invoke, @use, :static}
        ]
      end

      string = "(Ljava/lang/String;)V"
      io = "org.springframework.core.io."

      assert [%{arguments: [[{:text, "classpath:data/rates.csv"}]]}] =
               scan(new.(io <> "ClassPathResource", string, {:string, "data/rates.csv"}))

      assert [%{arguments: [[{:text, "file:/var/in/"}, {:parameter, 0}]]}] =
               scan(
                 new.(io <> "FileSystemResource", string, {:load, 0})
                 |> List.insert_at(2, {:string, "/var/in/"})
                 |> List.replace_at(3, {:load, 0})
                 |> List.insert_at(
                   4,
                   {:concat, "\u0001\u0001", [],
                    "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"}
                 ),
                 "(Ljava/lang/String;)V"
               )

      assert [%{arguments: [[{:text, "https://example.org/a"}]]}] =
               scan(new.(io <> "UrlResource", string, {:string, "https://example.org/a"}))

      get =
        {"org.springframework.context.ApplicationContext", "getResource",
         "(Ljava/lang/String;)Lorg/springframework/core/io/Resource;"}

      file = {"org.springframework.core.io.Resource", "getFile", "()Ljava/io/File;"}

      assert [%{arguments: [[{:text, "file:/etc/app.conf"}]]}] =
               scan([
                 {:load, 0},
                 {:string, "file:/etc/app.conf"},
                 {:invoke, get, :interface},
                 {:invoke, file, :interface},
                 {:invoke, @use, :static}
               ])

      utils =
        {"org.springframework.util.ResourceUtils", "getFile",
         "(Ljava/lang/String;)Ljava/io/File;"}

      assert [%{arguments: [[{:text, "classpath:keys/public.pem"}]]}] =
               scan([
                 {:string, "classpath:keys/public.pem"},
                 {:invoke, utils, :static},
                 {:invoke, @use, :static}
               ])
    end

    test "a getter or accessor is a property of its class, a platform method is not" do
      props = "io.sdmap.AppProperties"

      call = fn name, returns ->
        [
          {:load, 0},
          {:invoke, {props, name, "()" <> returns}, :virtual},
          {:invoke, @use, :static}
        ]
      end

      assert [%{arguments: [[{:property, {^props, "exportDir", "()Ljava/nio/file/Path;"}}]]}] =
               scan(call.("getExportDir", "Ljava/nio/file/Path;"), "(Lio/sdmap/AppProperties;)V")

      assert [%{arguments: [[{:property, {^props, "CSVPath", _}}]]}] =
               scan(call.("getCSVPath", "Ljava/lang/String;"), "(Lio/sdmap/AppProperties;)V")

      assert [%{arguments: [[{:property, {^props, "template", _}}]]}] =
               scan(
                 call.("template", "Lorg/springframework/core/io/Resource;"),
                 "(Lio/sdmap/AppProperties;)V"
               )

      # Not a property: a platform method, a number, or a call with arguments.
      lower = [
        {:load, 0},
        {:invoke, {"java.lang.String", "toLowerCase", "()Ljava/lang/String;"}, :virtual},
        {:invoke, @use, :static}
      ]

      assert [%{arguments: [[:unknown]]}] = scan(lower, "(Ljava/lang/String;)V")

      assert [%{arguments: [[:unknown]]}] =
               scan(call.("getSize", "I"), "(Lio/sdmap/AppProperties;)V")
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

  describe "render/2" do
    test "writes a field or property by the given function, and one {} for unknown parts" do
      field = {"io.sdmap.A", "dir", "Ljava/lang/String;"}
      property = {"io.sdmap.B", "name", "()Ljava/lang/String;"}

      text = fn
        ^field -> "${export.dir}"
        _ -> nil
      end

      value = [{:field, field}, {:text, "/"}, {:property, property}, :unknown, {:text, ".csv"}]
      assert Addresses.render(value, text) == "${export.dir}/{}.csv"
    end
  end
end
