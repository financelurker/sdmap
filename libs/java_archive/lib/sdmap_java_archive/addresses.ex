# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Addresses do
  @moduledoc """
  Reads how code assembles a text, such as a URL or a file path, that it
  passes to a call: from string constants, fields, parameters and values
  it cannot know.

      rest.getForObject("/orders/" + id + "/items", String.class);
      Files.write(dir.resolve(String.format("%s.csv", id)), lines);
      new File(base, name);

  `ClassFile.parse/2` runs it with the option `addresses`, which names the
  methods whose calls are of interest, on the instructions of each method
  (see `t:instruction/0`). Like `SdmapJavaArchive.Copies`, it simulates the
  operand stack in one pass, in bytecode order, without following jumps,
  and it is conservative: an instruction it does not model forgets the
  stack, and a value it cannot follow becomes `:unknown`.

  It follows:

    * string concatenation: `invokedynamic` with `StringConcatFactory`
      (`makeConcatWithConstants`, the form of Java 9 and later, whose
      recipe holds the constant parts, and `makeConcat`), `StringBuilder`
      and `StringBuffer` (`append`, `toString`), `String.concat`,
      `String.valueOf` and `String.format` / `formatted` (each format
      specifier is a value it cannot know);
    * paths: `Path.of` and `Paths.get` with several parts (joined with
      `/`), Apache Commons IO's `FileUtils.getFile` (with or without a
      parent `File`), `Path.resolve`, `new File(path)`, `new File(parent, child)`,
      and conversions such as `toFile`, `toPath`, `toString`, `toURI`;
    * URIs: `URI.create`, `new URI(text)`, `new URL(text)`, and Spring's
      `UriComponentsBuilder` and `UriBuilder` (`fromUriString`, `fromPath`,
      `fromHttpUrl`, `host`, `path`, `pathSegment`, `build`, `toUriString`);
    * HTTP requests with their method (`SdmapJavaArchive.Requests`);
    * Spring's resources, as their location with the prefix Spring gives
      it: `new ClassPathResource(path)` is `classpath:` and the path,
      `new FileSystemResource(path)`, `PathResource` and `FileUrlResource`
      are `file:` and the path, `new UrlResource(url)` is the URL, and
      `getResource(location)` of a `ResourceLoader` (an application
      context, for example) and `ResourceUtils.getFile` / `getURL` are
      the location as written; `getFile`, `getURL` and `getURI` keep the
      value;
    * messages, as the topic they name: `new ProducerRecord(topic, …)` and
      `new TopicPartition(topic, …)` of Kafka are their topic, and a message of Spring (`MessageBuilder`,
      `GenericMessage`) is the value of its header `kafka_topic`, also from
      a map (`Map.of`, `put`). One that names no topic is the empty value;
    * lists and sets: `List.of`, `Set.of`, `Arrays.asList`,
      `Collections.singletonList` and `Collections.singleton` are arrays of their arguments (a detail `{:array, values}`);
    * properties: a call without arguments that returns a text, path,
      URI, URL, Spring resource or list, such as a getter or a record's
      accessor, is the property of the class it is called on
      (`{:property, member}`), named without `get` (`getDir()` and
      `dir()` are both `dir`), unless that class belongs to the Java
      platform (`java.*`, `javax.*`, `jakarta.*` and the like).

  A value is a list of parts (`t:part/0`). `SdmapJavaFlow.Texts` follows
  those that other methods decide, such as a parameter, through the map.
  """

  alias SdmapJavaArchive.{Descriptor, Requests}

  import SdmapJavaArchive.Requests, only: [is_request: 1]

  @primitives ~w(boolean byte char short int long float double)

  @typedoc "A method or field as class, name and descriptor."
  @type member :: {String.t(), String.t(), String.t()}

  @typedoc """
  A part of a value: a `{:text, text}` the code holds as a constant, a
  `{:field, member}` whose value the code reads, a `{:property, member}`
  that a getter or accessor returns (the member names the property and
  the type it returns), a `{:parameter, index}` (from 0) of the method,
  or `:unknown`, a value computed at run time.
  """
  @type part ::
          {:text, String.t()}
          | {:field, member()}
          | {:property, member()}
          | {:parameter, non_neg_integer()}
          | {:setting, String.t()}
          | :unknown

  @typedoc "A value: its parts in order, adjacent texts joined."
  @type value :: [part()]

  @typedoc """
  A call of one of the methods asked for, with the value of each argument:
  what the scan could follow of a text, path or URI, `[:unknown]` for
  another reference it could not follow, `nil` for a number or an array.
  `occurrence` counts the calls of the same method before this one in the
  method (from 0), as in `ClassFile.call_site/0`. `receiver` is the value
  of the object an instance method is called on, such as the `File` of
  `file.delete()`, read like an argument; `nil` for a static method or a
  constructor. `details` says, for each argument, what else the scan knows
  of it (see `t:detail/0`), and `elements`, for an argument that is an
  array the code creates, the details of its elements in index order
  (such as the objects of `additionalInterceptors(new A(), new B())`),
  else `nil`.
  """
  @type site :: %{
          call: member(),
          occurrence: non_neg_integer(),
          arguments: [value() | nil],
          receiver: value() | nil,
          details: [detail()],
          elements: [[detail()] | nil]
        }

  @typedoc """
  What the scan knows of an argument besides a text: an integer constant
  (`{:int, n}`), an array it creates with the values of its elements in
  index order (`{:array, values}`, such as the varargs of
  `addPathPatterns("/a/**", "/b")`), an object it creates (`{:object,
  class}`, the class of `new`), a class constant (`{:class, class}`, of
  `X.class`), or `nil`. The name of a class constant
  (`X.class.getName()`) is a text.
  """
  @type detail ::
          {:int, integer()}
          | {:array, [value()]}
          | {:object, String.t()}
          | {:class, String.t()}
          | nil

  @typedoc """
  An instruction as the scan reads it: loads and stores of local
  variables, string and integer constants, other constants (`:push`),
  field reads, calls with their kind, string concatenation by
  `invokedynamic` (`{:concat, recipe, constants, descriptor}`, the recipe
  with `\\u0001` for each argument and `\\u0002` for each constant), other
  `invokedynamic` (`{:indy, descriptor}`), `new`, `dup`, `checkcast`
  (`:cast`), creating an array of references (`:new_array`), storing into
  one (`:array_store`), `pop`, and every other instruction (`:other`),
  which forgets the stack.
  """
  @type instruction ::
          {:load, non_neg_integer()}
          | {:store, non_neg_integer()}
          | {:string, String.t()}
          | {:class, String.t()}
          | {:int, integer()}
          | :push
          | {:get, member(), :static | :instance}
          | {:invoke, member(), :static | :special | :virtual | :interface}
          | {:concat, String.t(), [term()], String.t()}
          | {:indy, String.t()}
          | {:new, String.t()}
          | :dup
          | :cast
          | :new_array
          | :array_store
          | :pop
          | {:put, member()}
          | :other

  @builders ~w(java.lang.StringBuilder java.lang.StringBuffer)
  @uri_builder "org.springframework.web.util.UriComponentsBuilder"
  # Of a client, whose builder begins with the base URL of the client.
  @client_uri "org.springframework.web.util.UriBuilder"
  @uri_builders [@uri_builder, @client_uri]
  @uri_components "org.springframework.web.util.UriComponents"
  @file_utils "org.apache.commons.io.FileUtils"
  @class_path_resource "org.springframework.core.io.ClassPathResource"
  @file_resources ~w(org.springframework.core.io.FileSystemResource
                     org.springframework.core.io.PathResource
                     org.springframework.core.io.FileUrlResource)
  @url_resource "org.springframework.core.io.UrlResource"
  @resources [@class_path_resource, @url_resource | @file_resources]
  @resource_utils "org.springframework.util.ResourceUtils"
  @objects ["java.io.File", "java.net.URI", "java.net.URL" | @builders ++ @resources]
  @request_entity "org.springframework.http.RequestEntity"
  # Whose constructors take a topic first.
  @of_topic ~w(org.apache.kafka.clients.producer.ProducerRecord
               org.apache.kafka.common.TopicPartition)
  @message_builder "org.springframework.messaging.support.MessageBuilder"
  @messages ~w(org.springframework.messaging.support.GenericMessage
               org.springframework.messaging.MessageHeaders)
  @topic_header "kafka_topic"
  @maps ~w(java.util.HashMap java.util.LinkedHashMap java.util.TreeMap
           java.util.concurrent.ConcurrentHashMap)
  @identity ~w(toString toFile toPath toURI toUri toUriString toAbsolutePath normalize
               getPath getAbsolutePath getAbsoluteFile intern trim strip encode expand
               getFile getURL getURI)
  # Classes of the platform, whose methods are not properties of the code.
  @platform ~w(java. javax. jakarta. jdk. sun. com.sun.)
  # What a property can hold, as the return type in a descriptor.
  @property_types ~w(Ljava/lang/String; Ljava/io/File; Ljava/nio/file/Path; Ljava/net/URI;
                     Ljava/net/URL; Lorg/springframework/core/io/Resource; Ljava/util/List;)
  # Static methods that make a list of their arguments, or of an array.
  @lists [
    {"java.util.List", "of"},
    {"java.util.Arrays", "asList"},
    {"java.util.Collections", "singletonList"},
    {"java.util.Collections", "singleton"},
    {"java.util.Set", "of"}
  ]

  @doc """
  The calls of `targets` (class and method name) in a method's
  instructions, with the values of their arguments, in bytecode order.

  `descriptor` is the method's descriptor and `static?` whether it is
  static, so that its parameters are known.
  """
  @spec scan([instruction()], MapSet.t({String.t(), String.t()}), String.t(), boolean()) ::
          [site()]
  def scan(instructions, targets, descriptor, static?) do
    state = Map.merge(start(descriptor, static?), %{targets: targets, sites: []})
    state = Enum.reduce(instructions, state, &step/2)
    Enum.reverse(state.sites)
  end

  # The state before the first instruction. This and the functions below
  # without documentation are for `SdmapJavaArchive.TextFlow`.
  @doc false
  def start(descriptor, static?),
    do: %{stack: [], locals: parameters(descriptor, static?), heap: %{}, next: 0, seen: %{}}

  # `this` in slot 0 of an instance method, then each parameter by index;
  # `long` and `double` take two slots.
  defp parameters(descriptor, static?) do
    first = if static?, do: %{}, else: %{0 => :this}
    start = if static?, do: 0, else: 1

    descriptor
    |> types()
    |> Enum.with_index()
    |> Enum.reduce({first, start}, &parameter_slot/2)
    |> elem(0)
  end

  defp parameter_slot({type, index}, {acc, slot}) do
    size = if type in ["long", "double"], do: 2, else: 1
    {Map.put(acc, slot, {:value, [{:parameter, index}]}), slot + size}
  end

  ## The scan

  @doc false
  def step({:load, slot}, state), do: push(state, Map.get(state.locals, slot, :unknown))

  def step({:store, slot}, state) do
    {value, state} = pop(state)
    %{state | locals: Map.put(state.locals, slot, value)}
  end

  def step({:string, text}, state), do: push(state, {:value, [{:text, text}]})
  def step({:int, n}, state), do: push(state, {:int, n})
  def step(:push, state), do: push(state, :unknown)
  def step({:class, name}, state), do: push(state, {:class, name})

  def step({:get, field, :static}, state), do: push(state, {:value, [{:field, field}]})

  def step({:get, field, :instance}, state) do
    {_object, state} = pop(state)
    push(state, {:value, [{:field, field}]})
  end

  def step({:concat, recipe, constants, descriptor}, state) do
    {args, state} = pop_n(state, arity(descriptor))
    push(state, {:value, concat_recipe(recipe, constants, Enum.map(args, &text_of(state, &1)))})
  end

  def step({:indy, descriptor}, state) do
    {_args, state} = pop_n(state, arity(descriptor))
    push_result(state, descriptor)
  end

  def step({:new, class}, state)
      when class in @objects or class in @messages or
             class in [@uri_builder, @request_entity | @of_topic],
      do: allocate(state, {:value, []})

  def step({:new, class}, state), do: allocate(state, {:object, class})

  def step(:dup, %{stack: [top | _]} = state), do: push(state, top)
  def step(:dup, state), do: forget(state)
  def step(:cast, state), do: state

  def step(:new_array, state) do
    {_size, state} = pop(state)
    allocate(state, {:array, %{}})
  end

  def step(:array_store, %{stack: [value, {:int, index}, {:ref, ref} | rest]} = state) do
    case state.heap[ref] do
      {:array, items} ->
        %{
          state
          | stack: rest,
            heap: Map.put(state.heap, ref, {:array, Map.put(items, index, value)})
        }

      _ ->
        %{state | stack: rest}
    end
  end

  def step(:array_store, state), do: forget(state)

  def step(:pop, state), do: state |> pop() |> elem(1)

  def step({:invoke, {_class, _name, descriptor} = member, kind}, state) do
    {args, state} = pop_n(state, arity(descriptor))
    {receiver, state} = if kind == :static, do: {nil, state}, else: pop(state)
    state = record(state, member, receiver, args)
    invoke(state, member, receiver, args)
  end

  def step({:put, _field}, state), do: state |> pop() |> elem(1) |> pop() |> elem(1)
  def step(:other, state), do: forget(state)

  ## Calls

  defp record(state, {class, name, _} = member, receiver, args) do
    n = Map.get(state.seen, member, 0)
    state = %{state | seen: Map.put(state.seen, member, n + 1)}

    if MapSet.member?(state.targets, {class, name}) do
      types = types(elem(member, 2))

      arguments =
        args |> Enum.zip(types) |> Enum.map(fn {arg, type} -> argument(state, arg, type) end)

      on =
        if receiver == nil or name == "<init>",
          do: nil,
          else: argument(state, receiver, "java.lang.Object")

      site = %{
        call: member,
        occurrence: n,
        arguments: arguments,
        receiver: on,
        details: Enum.map(args, &detail(state, &1)),
        elements: Enum.map(args, &element_details(state, &1))
      }

      %{state | sites: [site | state.sites]}
    else
      state
    end
  end

  # The name of a class constant is a text.
  @doc false
  def invoke(state, {"java.lang.Class", name, _}, {:class, class}, [])
      when name in ["getName", "getTypeName", "getCanonicalName"],
      do: push(state, {:value, [{:text, class}]})

  # Constructors of the objects it follows: the text they are made of.
  def invoke(state, {class, "<init>", _}, {:ref, ref}, args)
      when class in @objects do
    texts = Enum.map(args, &text_of(state, &1))

    value =
      case {class, texts} do
        {"java.io.File", [parent, child]} -> join_path(parent, child)
        {@class_path_resource, [text | _]} -> join([{:text, "classpath:"}], text)
        {class, [text | _]} when class in @file_resources -> join([{:text, "file:"}], text)
        {@url_resource, [text]} -> text
        {"java.net.URL", [scheme, host | [_ | _] = rest]} -> url_of(scheme, host, List.last(rest))
        {_class, [text]} -> text
        {_class, []} -> []
        _other -> [:unknown]
      end

    %{state | heap: Map.put(state.heap, ref, {:value, value})}
  end

  def invoke(state, {@request_entity, "<init>", descriptor}, {:ref, ref}, args) do
    typed = Enum.zip_with(types(descriptor), args, &{&1, text_of(state, &2)})
    set(state, ref, Requests.created(typed))
  end

  def invoke(state, {class, _, descriptor} = member, receiver, args) when is_request(class) do
    on = if receiver != nil, do: text_of(state, receiver)

    case Requests.call(member, on, Enum.map(args, &text_of(state, &1))) do
      {:new, value} -> allocate(state, {:value, value})
      {:changed, value} -> change(state, receiver, value, descriptor)
      nil -> push_result(state, descriptor)
    end
  end

  # Messages: the topic that a record is created with, or that a header names.
  def invoke(state, {class, "<init>", _}, {:ref, ref}, [topic | _]) when class in @of_topic,
    do: set(state, ref, text_of(state, topic))

  def invoke(state, {class, "<init>", descriptor}, {:ref, ref}, args) when class in @messages do
    case Enum.zip(types(descriptor), args) |> List.last() do
      {"java.util.Map", headers} ->
        set(state, ref, topic_of(state, headers))

      {"org.springframework.messaging.MessageHeaders", headers} ->
        set(state, ref, text_of(state, headers))

      _payload ->
        state
    end
  end

  def invoke(state, {@message_builder, "withPayload", _}, nil, _args),
    do: allocate(state, {:value, []})

  def invoke(state, {@message_builder, "fromMessage", _}, nil, [message]),
    do: allocate(state, {:value, text_of(state, message)})

  def invoke(state, {@message_builder, "createMessage", _}, nil, [_payload, headers]),
    do: allocate(state, {:value, text_of(state, headers)})

  def invoke(state, {@message_builder, name, _}, receiver, args)
      when name in ~w(setHeader setHeaderIfAbsent setHeaders copyHeaders copyHeadersIfAbsent
                      removeHeader removeHeaders) do
    topic = header(name, text_of(state, receiver), args, state)

    case receiver do
      {:ref, ref} -> state |> set(ref, topic) |> push(receiver)
      _ -> allocate(state, {:value, topic})
    end
  end

  # Of a map, only the topic that it names as headers counts.
  def invoke(state, {class, "<init>", descriptor}, {:ref, ref}, args) when class in @maps do
    topic =
      case Enum.zip(types(descriptor), args) do
        [{"java.util.Map", copied} | _] -> topic_of(state, copied)
        _ -> []
      end

    %{state | heap: Map.put(state.heap, ref, {:map, topic})}
  end

  def invoke(state, {"java.util." <> _, name, descriptor}, {:ref, ref}, [_, value] = args)
      when name in ~w(put putIfAbsent) do
    state = handed(state, [value], descriptor)

    case state.heap[ref] do
      {:map, topic} ->
        set = if name == "put", do: "setHeader", else: "setHeaderIfAbsent"
        topic = header(set, topic, args, state)
        push_result(%{state | heap: Map.put(state.heap, ref, {:map, topic})}, descriptor)

      _ ->
        push_result(state, descriptor)
    end
  end

  def invoke(state, {class, name, "(Ljava/lang/Object;" <> _}, nil, args)
      when {class, name} in [{"java.util.Map", "of"}, {"java.util.Collections", "singletonMap"}] do
    topic = args |> Enum.chunk_every(2) |> Enum.reduce([], &header("setHeader", &2, &1, state))
    allocate(state, {:map, topic})
  end

  def invoke(state, {class, "append", _} = member, {:ref, ref} = receiver, [arg])
      when class in @builders do
    appended = text_of(state, arg, member)
    state |> update(ref, &join(&1, appended)) |> push(receiver)
  end

  def invoke(state, {@uri_builder, name, _}, nil, [arg | _])
      when name in ~w(fromUriString fromPath fromHttpUrl fromUri) do
    allocate(state, {:value, text_of(state, arg)})
  end

  def invoke(state, {@uri_builder, "newInstance", _}, nil, []),
    do: allocate(state, {:value, []})

  def invoke(state, {class, name, descriptor}, receiver, [arg])
      when class in @uri_builders and name in ~w(host path pathSegment) and receiver != nil do
    on = text_of(state, receiver)

    value =
      case name do
        "host" -> with_host(on, text_of(state, arg))
        "path" -> join(on, text_of(state, arg))
        "pathSegment" -> Enum.reduce(array_texts(state, arg), on, &join_path(&2, &1))
      end

    change(state, receiver, value, descriptor)
  end

  def invoke(state, {@client_uri, "build", _}, receiver, _args),
    do: push(state, {:value, text_of(state, receiver)})

  def invoke(state, {@client_uri, "replacePath", descriptor}, receiver, _args),
    do: change(state, receiver, [:unknown], descriptor)

  # What else it takes is no part of the address, such as the query.
  def invoke(state, {@client_uri, _name, descriptor}, receiver, _args) when receiver != nil,
    do: change(state, receiver, text_of(state, receiver), descriptor)

  def invoke(state, {class, name, descriptor}, {:ref, _} = receiver, _args)
      when class in [@uri_builder, @uri_components] and name not in @identity and
             name not in ["build", "buildAndExpand"] do
    if String.ends_with?(descriptor, "L" <> internal(@uri_builder) <> ";"),
      do: push(state, receiver),
      else: push_result(state, descriptor)
  end

  def invoke(state, {"java.lang.String", "format", _}, nil, [format, _args]),
    do: push(state, {:value, format(text_of(state, format)) || [:unknown]})

  def invoke(state, {"java.lang.String", "formatted", _}, format, [_args]),
    do: push(state, {:value, format(text_of(state, format)) || [:unknown]})

  def invoke(state, {"java.lang.String", "concat", _}, receiver, [arg]),
    do: push(state, {:value, join(text_of(state, receiver), text_of(state, arg))})

  def invoke(state, {"java.lang.String", "valueOf", "(Ljava/lang/Object;)" <> _}, nil, [arg]),
    do: push(state, {:value, text_of(state, arg)})

  def invoke(state, {"java.net.URI", "create", _}, nil, [arg]),
    do: push(state, {:value, text_of(state, arg)})

  def invoke(state, {class, name, _}, nil, [first, more])
      when {class, name} in [{"java.nio.file.Path", "of"}, {"java.nio.file.Paths", "get"}] do
    texts = [text_of(state, first) | array_texts(state, more)]
    push(state, {:value, Enum.reduce(tl(texts), hd(texts), &join_path(&2, &1))})
  end

  def invoke(state, {@file_utils, "getFile", _}, nil, [parts]),
    do: push(state, {:value, join_parts(array_texts(state, parts))})

  def invoke(state, {@file_utils, "getFile", _}, nil, [directory, parts]),
    do: push(state, {:value, join_parts([text_of(state, directory) | array_texts(state, parts)])})

  def invoke(state, {"java.nio.file.Path", "resolve", _}, receiver, [arg]),
    do: push(state, {:value, join_path(text_of(state, receiver), text_of(state, arg))})

  # A ResourceLoader's location, as written.
  def invoke(
        state,
        {_class, "getResource", "(Ljava/lang/String;)Lorg/springframework/core/io/Resource;"},
        receiver,
        [arg]
      )
      when receiver != nil,
      do: push(state, {:value, text_of(state, arg)})

  def invoke(state, {@resource_utils, name, "(Ljava/lang/String;)" <> _}, nil, [arg])
      when name in ~w(getFile getURL),
      do: push(state, {:value, text_of(state, arg)})

  def invoke(state, {_class, name, descriptor}, receiver, [])
      when name in @identity and receiver != nil do
    if String.ends_with?(descriptor, ")V"),
      do: state,
      else: push(state, {:value, text_of(state, receiver)})
  end

  def invoke(state, {_class, "build", descriptor}, {:ref, ref} = receiver, _args) do
    cond do
      String.ends_with?(descriptor, ")V") -> state
      match?({:object, _}, state.heap[ref]) -> push(state, :unknown)
      true -> push(state, receiver)
    end
  end

  def invoke(state, {_class, "buildAndExpand", descriptor}, {:ref, ref} = receiver, _args) do
    if match?({:object, _}, state.heap[ref]),
      do: push_result(state, descriptor),
      else: push(state, receiver)
  end

  def invoke(state, {class, name, descriptor}, nil, args) when {class, name} in @lists do
    case {descriptor, args} do
      {"([" <> _, [array]} -> push(state, array)
      _ -> allocate(state, {:array, args |> Enum.with_index(&{&2, &1}) |> Map.new()})
    end
  end

  def invoke(state, {class, name, "()" <> returns}, receiver, [])
      when receiver != nil and returns in @property_types and name != "<init>" do
    if platform?(class),
      do: push(state, :unknown),
      else: push(state, {:value, [{:property, {class, property_name(name), "()" <> returns}}]})
  end

  def invoke(state, {_class, _name, descriptor}, receiver, args),
    do: state |> handed([receiver | args], descriptor) |> push_result(descriptor)

  # An object that a call changes, and gives again if it builds something.
  defp change(state, receiver, value, descriptor) do
    known? = match?({:ref, _}, receiver)
    state = if known?, do: set(state, elem(receiver, 1), value), else: state

    cond do
      not String.ends_with?(descriptor, "Builder;") -> push_result(state, descriptor)
      known? -> push(state, receiver)
      true -> allocate(state, {:value, value})
    end
  end

  # A host takes the place of the base URL that the builder of a client begins with.
  defp with_host([{:parameter, _} | path], host), do: with_host([:unknown | path], host)
  defp with_host([:unknown | path], host), do: with_host([], join(host, path))
  defp with_host([], host), do: join([{:text, "http://"}], host)
  defp with_host(named, _host), do: named

  defp url_of(scheme, host, file),
    do: scheme |> join([{:text, "://"}]) |> join(host) |> join(file)

  # The topic of a message or map after a call sets a header.
  defp header("setHeader", topic, [key, value], state) do
    case text_of(state, key) do
      [{:text, @topic_header}] -> text_of(state, value)
      [{:text, _}] -> topic
      _ -> [:unknown]
    end
  end

  defp header("setHeaderIfAbsent", [], args, state), do: header("setHeader", [], args, state)
  defp header("copyHeadersIfAbsent", [], [map], state), do: topic_of(state, map)

  defp header("copyHeaders", topic, [map], state),
    do: with([] <- topic_of(state, map), do: topic)

  defp header("removeHeader", topic, [key], state) do
    case text_of(state, key) do
      [{:text, @topic_header}] -> []
      [{:text, _}] -> topic
      _ -> [:unknown]
    end
  end

  defp header(name, topic, _args, _state) when name in ~w(setHeaderIfAbsent copyHeadersIfAbsent),
    do: topic

  defp header(_name, _topic, _args, _state), do: [:unknown]

  # The topic that a map of headers names.
  defp topic_of(state, map) do
    with {:ref, ref} <- map, {:map, topic} <- state.heap[ref], do: topic, else: (_ -> [:unknown])
  end

  # Code that is given a map or the builder of a message may change it.
  defp handed(state, values, descriptor) do
    for {:ref, ref} <- values, reduce: state do
      state -> %{state | heap: Map.update!(state.heap, ref, &changed(&1, descriptor))}
    end
  end

  defp changed({:map, _}, _descriptor), do: {:map, [:unknown]}

  defp changed({:value, _} = value, descriptor) do
    if String.contains?(descriptor, internal(@message_builder) <> ";"),
      do: {:value, [:unknown]},
      else: value
  end

  defp changed(object, _descriptor), do: object

  @doc false
  def platform?(class), do: String.starts_with?(class, @platform)

  @doc """
  The property a getter gives: `getDir` is `dir`, `getCSVPath` is
  `CSVPath` (as `java.beans.Introspector.decapitalize` does); other names
  stay.
  """
  @spec property_name(String.t()) :: String.t()
  def property_name("get" <> <<c::utf8, rest::binary>> = name) do
    cond do
      c not in ?A..?Z -> name
      match?(<<d::utf8, _::binary>> when d in ?A..?Z, rest) -> <<c::utf8>> <> rest
      true -> String.downcase(<<c::utf8>>) <> rest
    end
  end

  def property_name(name), do: name

  defp join_parts([]), do: [:unknown]
  defp join_parts([first | rest]), do: Enum.reduce(rest, first, &join_path(&2, &1))

  ## Values

  # The value of an argument for a site: a text, path or URI the scan
  # followed, `[:unknown]` for another reference, nil for a number or an
  # array.
  defp argument(_state, {:value, parts}, _type), do: parts

  defp argument(state, {:ref, ref}, type) do
    case state.heap[ref] do
      {:value, parts} -> parts
      _ -> unknown(type)
    end
  end

  defp argument(_state, _other, type), do: unknown(type)

  # What else an argument is, where the scan knows: an integer constant,
  # an array with the values of its elements, or an object it creates.
  defp detail(_state, {:int, n}), do: {:int, n}
  defp detail(_state, {:class, name}), do: {:class, name}

  defp detail(state, {:ref, ref} = value) do
    case state.heap[ref] do
      {:array, _} -> {:array, array_values(state, value)}
      {:object, class} -> {:object, class}
      _ -> nil
    end
  end

  defp detail(_state, _value), do: nil

  # The details of the elements of an array the code creates, in index
  # order; nil for any other value.
  defp element_details(state, {:ref, ref}) do
    case state.heap[ref] do
      {:array, items} -> items |> in_order(0) |> Enum.map(&detail(state, &1))
      _ -> nil
    end
  end

  defp element_details(_state, _value), do: nil

  # A reference that the scan could not follow may be a text; a number or
  # an array is not.
  defp unknown(type) do
    if type in @primitives or String.ends_with?(type, "[]"), do: nil, else: [:unknown]
  end

  @doc false
  def types(descriptor) do
    case Descriptor.method(descriptor) do
      {:ok, {params, _}} -> params
      :error -> []
    end
  end

  # What a stack value contributes to a text; `member` is the `append`
  # whose descriptor says how a number is written.
  defp text_of(state, value, member \\ nil)
  defp text_of(_state, {:value, parts}, _member), do: parts

  defp text_of(_state, {:int, n}, {_, _, "(C)" <> _}) when n in 0..0x10FFFF,
    do: [{:text, <<n::utf8>>}]

  defp text_of(_state, {:int, n}, _member), do: [{:text, Integer.to_string(n)}]

  defp text_of(state, {:ref, ref}, _member) do
    case state.heap[ref] do
      {:value, parts} -> parts
      _ -> [:unknown]
    end
  end

  defp text_of(_state, _value, _member), do: [:unknown]

  # The texts of a reference array's elements, in index order; a missing
  # index ends them.
  defp array_texts(state, {:ref, ref}) do
    case state.heap[ref] do
      {:array, items} ->
        items |> in_order(0) |> Enum.map(&text_of(state, &1))

      _ ->
        []
    end
  end

  defp array_texts(_state, _value), do: []

  # The values of an array's elements as arguments of type Object, in
  # index order; a missing index ends them.
  defp array_values(state, {:ref, ref}) do
    case state.heap[ref] do
      {:array, items} ->
        items |> in_order(0) |> Enum.map(&argument(state, &1, "java.lang.Object"))

      _ ->
        []
    end
  end

  defp in_order(items, i) do
    case Map.fetch(items, i) do
      {:ok, v} -> [v | in_order(items, i + 1)]
      :error -> []
    end
  end

  @doc """
  The value that `makeConcatWithConstants` makes of the values `args`:
  in its recipe, `\\u0001` takes the next argument, `\\u0002` the next
  constant, other characters are text.
  """
  @spec concat_recipe(String.t(), [term()], [value()]) :: value()
  def concat_recipe(recipe, constants, args) do
    {parts, _, _} =
      recipe
      |> String.codepoints()
      |> Enum.reduce({[], args, constants}, fn
        "\u0001", {acc, [a | as], cs} -> {join(acc, a), as, cs}
        "\u0002", {acc, as, [c | cs]} -> {join(acc, constant_text(c)), as, cs}
        char, {acc, as, cs} -> {join(acc, [{:text, char}]), as, cs}
      end)

    parts
  end

  defp constant_text(text) when is_binary(text), do: [{:text, text}]
  defp constant_text(n) when is_integer(n), do: [{:text, Integer.to_string(n)}]
  defp constant_text(_other), do: [:unknown]

  # A format string's parts, each specifier unknown (`%%` and `%n` are
  # text), or nil if the format is not text the code holds.
  defp format(parts) do
    if Enum.all?(parts, &match?({:text, _}, &1)) do
      text = Enum.map_join(parts, fn {:text, t} -> t end)

      ~r/%(?:%|n|[-#+ 0,(<]*\d*(?:\.\d+)?[a-zA-Z])/
      |> Regex.split(text, include_captures: true)
      |> Enum.reduce([], fn
        "%%", acc -> join(acc, [{:text, "%"}])
        "%n", acc -> join(acc, [{:text, "\n"}])
        "%" <> _, acc -> join(acc, [:unknown])
        "", acc -> acc
        t, acc -> join(acc, [{:text, t}])
      end)
    end
  end

  @doc """
  Joins two values: adjacent texts become one, adjacent unknown parts one.

      iex> SdmapJavaArchive.Addresses.join([{:text, "/orders/"}, :unknown], [:unknown, {:text, "/items"}])
      [{:text, "/orders/"}, :unknown, {:text, "/items"}]
  """
  @spec join(value(), value()) :: value()
  def join(a, b), do: Enum.reduce(b, Enum.reverse(a), &add/2) |> Enum.reverse()

  defp add({:text, ""}, acc), do: acc
  defp add({:text, t}, [{:text, s} | rest]), do: [{:text, s <> t} | rest]
  defp add(:unknown, [:unknown | _] = acc), do: acc
  defp add(part, acc), do: [part | acc]

  # Two path values joined with one `/`.
  defp join_path(a, b) do
    cond do
      a == [] -> b
      b == [] -> a
      ends_with_slash?(a) or starts_with_slash?(b) -> join(a, b)
      true -> a |> join([{:text, "/"}]) |> join(b)
    end
  end

  defp ends_with_slash?(parts) do
    case List.last(parts) do
      {:text, t} -> String.ends_with?(t, "/")
      _ -> false
    end
  end

  defp starts_with_slash?([{:text, "/" <> _} | _]), do: true
  defp starts_with_slash?(_parts), do: false

  ## Rendering

  @doc """
  Writes a value as text: texts as they are, `{}` for unknown parts and
  parameters, and for a field or property what `field_text` gives (such
  as the `${…}` expression of its `@Value` annotation), or `{}` if it
  gives nil. A `:setting` is the expression that it has, such as `${app.dir}`.
  Adjacent parts that are not known give one `{}`.

      iex> SdmapJavaArchive.Addresses.render([{:text, "/orders/"}, :unknown, {:text, "/items"}], fn _ -> nil end)
      "/orders/{}/items"
  """
  @spec render(value(), (member() -> String.t() | nil)) :: String.t()
  def render(value, field_text) do
    value
    |> Enum.map(fn
      {:text, _} = text -> [text]
      {:setting, text} -> [{:text, text}]
      {kind, f} when kind in [:field, :property] -> known(field_text.(f))
      _unknown -> [:unknown]
    end)
    |> Enum.reduce([], &join(&2, &1))
    |> Enum.map_join(fn
      {:text, t} -> t
      :unknown -> "{}"
    end)
  end

  defp known(nil), do: [:unknown]
  defp known(text), do: [{:text, text}]

  @doc """
  Whether a value has a constant part to anchor it: a text other than
  separators (`/`, `.`, `:`) or a field.

      iex> SdmapJavaArchive.Addresses.anchored?([{:text, "/"}, :unknown])
      false
      iex> SdmapJavaArchive.Addresses.anchored?([{:text, "/orders/"}, :unknown])
      true
  """
  @spec anchored?(value()) :: boolean()
  def anchored?(value) do
    Enum.any?(value, fn
      {:text, t} -> String.replace(t, ~r{[/.:]}, "") != ""
      {:field, _} -> true
      _ -> false
    end)
  end

  ## Stack

  @doc false
  def push(state, value), do: %{state | stack: [value | state.stack]}

  @doc false
  def push_result(state, descriptor) do
    if String.ends_with?(descriptor, ")V"), do: state, else: push(state, :unknown)
  end

  @doc false
  def pop(%{stack: [top | rest]} = state), do: {top, %{state | stack: rest}}
  def pop(state), do: {:unknown, state}

  # The last n values, first argument first.
  @doc false
  def pop_n(state, n) do
    {values, state} =
      Enum.reduce(1..n//1, {[], state}, fn _, {acc, s} ->
        {v, s} = pop(s)
        {[v | acc], s}
      end)

    {values, state}
  end

  defp forget(state), do: %{state | stack: []}

  @doc false
  def allocate(state, object) do
    ref = state.next
    %{state | heap: Map.put(state.heap, ref, object), next: ref + 1} |> push({:ref, ref})
  end

  defp set(state, ref, parts), do: %{state | heap: Map.put(state.heap, ref, {:value, parts})}

  defp update(state, ref, fun) do
    case state.heap[ref] do
      {:value, parts} -> %{state | heap: Map.put(state.heap, ref, {:value, fun.(parts)})}
      _ -> state
    end
  end

  @doc false
  def arity(descriptor) do
    case Descriptor.method(descriptor) do
      {:ok, {params, _}} -> length(params)
      :error -> 0
    end
  end

  defp internal(class), do: String.replace(class, ".", "/")
end
