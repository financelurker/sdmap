# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.ClassFile do
  @moduledoc """
  Parses Java class files (JVM specification, chapter 4) into plain data.

  The parser reads what the map needs: the class, its super class and
  interfaces, fields, methods, annotations (visible and invisible, including
  parameter annotations), the methods each method calls (including lambda
  bodies reached through `invokedynamic`), the string constants each method
  loads, the classes the class refers to, and, for a `module-info.class`,
  its module descriptor (`t:module_info/0`; `nil` for other classes).

  A method's `calls` are sorted and without duplicates; `call_order` holds
  the same calls in the order of their first occurrence in the bytecode.
  `invocations` holds each call with the way the bytecode invokes it (see
  `t:invocation/0`), in the order of first occurrence, once per pair.
  `lambdas` holds each lambda and method reference with the interface method
  it implements (see `t:lambda/0`), in the order of first occurrence.
  `sequence` holds the string constants, class constants (`X.class`),
  static field reads, calls and lambda targets in bytecode order, with repeats, up to #{10_000} entries; analyzers use it
  to pair a call with the constants and method references before it, or
  let `call_sites/2` do so.

  A class's `signature` holds its generic super class and interfaces, as
  read by `SdmapJavaArchive.Signature` from its `Signature` attribute, such
  as `org.springframework.data.repository.CrudRepository<com.example.Owner,
  java.lang.Long>`; it is `nil` for a class without one (or with one that
  does not follow the grammar).

  A field's `signature` is its generic type, and a method's `signature`
  the generic types of its parameters and result, read by
  `SdmapJavaArchive.Signature` from their `Signature` attributes; `nil`
  without one (or with one that does not follow the grammar).

  A method's `parameter_names` are the names of its parameters, in the
  order of its descriptor: from its `MethodParameters` attribute (written
  with `javac -parameters`), else from the debug information
  (`LocalVariableTable`) of its code; `nil` unless every parameter has a
  name there.

  A method's `property` is set when it is a plain **accessor** of a field
  of its own class, by its bytecode, not its name: an instance method whose
  whole body returns the field (`{:read, field}`, a getter or a record
  component's accessor) or stores its only parameter in the field and
  returns nothing (`{:write, field}`, a setter). The types must match. A
  getter that computes its value, or a setter that does more than store,
  is no accessor. A fluent setter stores its only parameter in the field
  and returns `this`, typed as its own class (`{:fluent, field}`), as the
  methods of a builder do.

  A method's `chain` marks the other shapes of methods that return the
  object itself, by their bytecode: `:self` returns `this` and takes
  nothing; `{:self, method}` returns what `method`, called on `this`
  without arguments, returns; `{:set, field, method}` stores its only
  parameter in the field and then returns as `{:self, method}` does (a
  builder whose setters return `self()`); `{:add, field}` adds its only
  parameter to the collection in the field, made first if it is `null`,
  and returns `this` (a builder's method that adds one element). Whether
  `method` returns `this` depends on the classes that override it.

  Class files are untrusted input: they are only parsed, never loaded. A
  malformed class file yields `{:error, reason}`, never an exception.
  Annotations nested deeper than #{32} levels are malformed.
  """

  import Bitwise

  alias SdmapJavaArchive.{
    Addresses,
    ControlFlow,
    Copies,
    Descriptor,
    ModifiedUtf8,
    Paths,
    Signature,
    TextFlow,
    Weaving
  }

  @max_depth 32
  @metafactories ["metafactory", "altMetafactory"]

  @typedoc ~S(An annotation as JSON-compatible data: `%{"type" => ..., "values" => %{...}}`.)
  @type annotation :: map()

  @typedoc "A method that returns the object itself (see the module documentation)."
  @type chain ::
          :self
          | {:self, {String.t(), String.t(), String.t()}}
          | {:set, String.t(), {String.t(), String.t(), String.t()}}
          | {:add, String.t()}

  @typedoc "A method or constructor."
  @type method :: %{
          name: String.t(),
          descriptor: String.t(),
          access: [String.t()],
          annotations: [annotation()],
          parameter_annotations: [[annotation()]],
          calls: [{String.t(), String.t(), String.t()}],
          call_order: [{String.t(), String.t(), String.t()}],
          invocations: [invocation()],
          strings: [String.t()],
          sequence: [sequence_entry()],
          lambdas: [lambda()],
          classes: [String.t()],
          control_flow: map() | nil,
          property: {:read | :write | :fluent, String.t()} | nil,
          chain: chain() | nil,
          arguments: [argument()],
          copies: [Copies.copy()],
          parameter_fields: [Copies.parameter_field()],
          addresses: [Addresses.site()],
          address_references: [Addresses.member()],
          paths: Paths.t() | nil,
          text_flow: TextFlow.t() | nil,
          signature: Signature.method_signature() | nil,
          parameter_names: [String.t()] | nil,
          throws: [String.t()],
          join_points: [Weaving.join_point()]
        }

  @typedoc """
  The type of the last argument of a call of a method that `parse/2` was
  asked for (option `arguments`), as far as the bytecode before the call
  shows it: `{:exact, class}` for an object just created (`new X(...)`),
  `{:declared, class}` for the declared type of what is passed (the return
  type of a call, the type of a field, of a cast, of a local variable or a
  parameter), or `nil`. The instructions are read in order, without
  following jumps, so it is a heuristic. `occurrence` counts the calls of
  the same method before this one in the method (from 0), as in
  `call_site/0`. A method reference (`em::persist`) counts as a call with
  `lambda: true`, `occurrence` then counts the references to the method,
  and the type is that of the objects it is handed.
  """
  @type argument :: %{
          call: {String.t(), String.t(), String.t()},
          occurrence: non_neg_integer(),
          lambda: boolean(),
          type: {:exact | :declared, String.t()} | nil
        }

  @typedoc """
  A call and how it is invoked: `:static` (`invokestatic`), `:special`
  (`invokespecial`: constructors, private methods and `super` calls),
  `:virtual` (`invokevirtual`) or `:interface` (`invokeinterface`). The
  target of a lambda or method reference (`invokedynamic`) gets the kind of
  its method handle: `REF_invokeStatic` is `:static`, `REF_invokeSpecial`
  and `REF_newInvokeSpecial` are `:special`, `REF_invokeVirtual` is
  `:virtual` and `REF_invokeInterface` is `:interface`. Only `:virtual`
  and `:interface` calls may reach another method than the one named, by
  overriding.
  """
  @type invocation ::
          {{String.t(), String.t(), String.t()}, :static | :special | :virtual | :interface}

  @typedoc """
  A lambda or method reference that a method creates with
  `LambdaMetafactory` (`invokedynamic`): the method it calls (the lambda
  body, or the method referred to) and the interface method it
  implements, as the call site names it: the functional interface (the
  return type of the call site), the method's name and its descriptor
  (`samMethodType`). The two descriptors differ: the lambda body takes the
  captured values as parameters too.
  """
  @type lambda :: {{String.t(), String.t(), String.t()}, {String.t(), String.t(), String.t()}}

  @typedoc """
  An entry of a method's `sequence`: a string constant, a class constant
  (`X.class`, by class name), a call, the target of a lambda or method
  reference (`invokedynamic`), or a field that is read: any static field
  (`getstatic`), such as an enum constant, and instance fields of type
  `String` (`getfield`).
  """
  @type sequence_entry ::
          {:string, String.t()}
          | {:class, String.t()}
          | {:call, {String.t(), String.t(), String.t()}}
          | {:lambda, {String.t(), String.t(), String.t()}}
          | {:field, {String.t(), String.t(), String.t()}}

  @typedoc "A field."
  @type field :: %{
          name: String.t(),
          descriptor: String.t(),
          access: [String.t()],
          annotations: [annotation()],
          signature: String.t() | nil
        }

  @typedoc """
  The module descriptor of a `module-info.class` (its `Module` attribute):
  the module's name, the packages it exports (dotted, each with the
  modules it exports them to, empty for all) and the modules it requires,
  in the order of the class file.
  """
  @type module_info :: %{
          name: String.t(),
          exports: [%{package: String.t(), to: [String.t()]}],
          requires: [String.t()]
        }

  @typedoc "A parsed class. Class names are dotted, such as `java.lang.String`."
  @type t :: %{
          name: String.t(),
          major_version: non_neg_integer(),
          kind: String.t(),
          access: [String.t()],
          super: String.t() | nil,
          interfaces: [String.t()],
          source_file: String.t() | nil,
          signature: Signature.class_signature() | nil,
          annotations: [annotation()],
          fields: [field()],
          methods: [method()],
          references: [String.t()],
          module: module_info() | nil,
          woven:
            %{
              advice: %{{String.t(), String.t()} => [Weaving.woven()]},
              closures: [String.t()]
            }
            | nil
        }

  @class_flags [
    {0x0001, "public"},
    {0x0010, "final"},
    {0x0400, "abstract"},
    {0x1000, "synthetic"}
  ]
  @field_flags [
    {0x0001, "public"},
    {0x0002, "private"},
    {0x0004, "protected"},
    {0x0008, "static"},
    {0x0010, "final"},
    {0x0040, "volatile"},
    {0x0080, "transient"},
    {0x1000, "synthetic"},
    {0x4000, "enum"}
  ]
  @method_flags [
    {0x0001, "public"},
    {0x0002, "private"},
    {0x0004, "protected"},
    {0x0008, "static"},
    {0x0010, "final"},
    {0x0020, "synchronized"},
    {0x0040, "bridge"},
    {0x0080, "varargs"},
    {0x0100, "native"},
    {0x0400, "abstract"},
    {0x1000, "synthetic"}
  ]

  @doc """
  Parses a class file.

  With the option `control_flow: true`, each method with code gets its
  `control_flow`, the graph `SdmapJavaArchive.ControlFlow` builds; otherwise
  it is `nil`.

  The option `arguments` names methods as class and method name, such as
  `[{"org.springframework.context.ApplicationEventPublisher",
  "publishEvent"}]`; each method with code gets, in `arguments`, the type
  of the last argument of each call of them (see `t:argument/0`).
  Without it, `arguments` is empty.

  With the option `copies: true`, each method with code gets, in `copies`,
  the values its code copies from one object into another, and in
  `parameter_fields`, the parameters it stores in fields of its class (see
  `SdmapJavaArchive.Copies`); otherwise both are empty.

  The option `addresses` names methods as class and method name, like
  `arguments`; each method with code gets, in `addresses`, the calls of
  them with the texts, paths and URIs its code passes, as far as it can
  follow how they are assembled (see `SdmapJavaArchive.Addresses`). Without
  it, `addresses` is empty. `address_references` has the methods asked for
  that the method refers to (`jdbc::execute`), for `SdmapJavaFlow.Texts`.

  The option `paths` names methods as class and method name, like
  `arguments`; each method with code gets, in `paths`, what it returns on
  each path through its code and the calls of them on the way (see
  `SdmapJavaArchive.Paths`). Without it, `paths` is nil.

  With the option `text_flow: true`, each method with code gets, in
  `text_flow`, the texts it passes to calls, returns and stores, with
  where they come from (see `SdmapJavaArchive.TextFlow`); otherwise it is
  nil. `{enum?, gives}` instead of `true` says whether a class is one of an
  enum, and what a call of a library gives (`t:SdmapJavaArchive.TextFlow.gives/0`)
  at `{method, occurrence}`.

  A class that the compiler of AspectJ wove aspects into is read as it was
  before (see `SdmapJavaArchive.Weaving`); its `woven` holds the advice
  round each method, by name and descriptor, and the closures that its code
  still uses. The option `advice` decides which advice stands for the
  execution of a method; without it, all that is not within the method.

  With the option `join_points: true`, each method gets, in `join_points`,
  the places within it at which AspectJ can weave advice; the nodes of its
  `control_flow` have them in `"woven"`. Otherwise it is empty.
  """
  @spec parse(binary(), keyword()) :: {:ok, t()} | {:error, atom()}
  def parse(bytes, opts \\ [])

  def parse(<<0xCAFEBABE::32, _minor::16, major::16, count::16, rest::binary>>, opts) do
    {pool, rest} = constant_pool(rest, 1, count, %{})

    options =
      {Keyword.get(opts, :control_flow, false), MapSet.new(Keyword.get(opts, :arguments, [])),
       Keyword.get(opts, :copies, false), MapSet.new(Keyword.get(opts, :addresses, [])),
       Keyword.get(opts, :text_flow, false)}

    paths = if Keyword.has_key?(opts, :paths), do: MapSet.new(Keyword.get(opts, :paths))
    weaving = {Keyword.get(opts, :advice, &not_within/1), Keyword.get(opts, :join_points, false)}
    {:ok, body(rest, pool, major, options, paths, weaving)}
  rescue
    # Structural mismatches in untrusted bytes surface as match errors.
    _ in [MatchError, CaseClauseError, FunctionClauseError, KeyError, ArgumentError] ->
      {:error, :malformed_class_file}
  catch
    {:class_file, reason} -> {:error, reason}
  end

  def parse(_bytes, _opts), do: {:error, :not_a_class_file}

  @doc """
  The super class and the interfaces of a class whose file `parse/2` cannot read, where only what
  comes after them is broken.

      iex> SdmapJavaArchive.ClassFile.above("no class file")
      :error
  """
  @spec above(binary()) :: {:ok, %{super: String.t() | nil, interfaces: [String.t()]}} | :error
  def above(<<0xCAFEBABE::32, _version::32, count::16, rest::binary>>) do
    {pool, rest} = constant_pool(rest, 1, count, %{})
    {head, _rest} = head(rest, pool)
    {:ok, Map.take(head, [:super, :interfaces])}
  rescue
    _ in [MatchError, CaseClauseError, FunctionClauseError, KeyError, ArgumentError] -> :error
  catch
    {:class_file, _reason} -> :error
  end

  def above(_bytes), do: :error

  @doc """
  The types directly above a class, and the methods that it declares for the classes below it,
  each by its name and number of parameters. Their code is not read.

      iex> SdmapJavaArchive.ClassFile.declares("no class file")
      :error
  """
  @spec declares(binary()) ::
          {:ok, %{above: [String.t()], methods: MapSet.t({String.t(), non_neg_integer()})}}
          | :error
  def declares(<<0xCAFEBABE::32, _version::32, count::16, rest::binary>>) do
    {pool, rest} = constant_pool(rest, 1, count, %{})
    {head, rest} = head(rest, pool)
    {_fields, rest} = members(rest, pool)
    {methods, _rest} = members(rest, pool)

    declared =
      for %{access: access, name: "" <> name, descriptor: descriptor} <- methods,
          (access &&& 0x000A) == 0 and not String.starts_with?(name, "<"),
          {:ok, {parameters, _returns}} <- [Descriptor.method(descriptor)],
          into: MapSet.new(),
          do: {name, length(parameters)}

    {:ok, %{above: Enum.reject([head.super | head.interfaces], &is_nil/1), methods: declared}}
  rescue
    _ in [MatchError, CaseClauseError, FunctionClauseError, KeyError, ArgumentError] -> :error
  catch
    {:class_file, _reason} -> :error
  end

  def declares(_bytes), do: :error

  @doc """
  The exceptions that each method of a class declares to throw, by its name
  and descriptor; none if the class file cannot be read.

      iex> SdmapJavaArchive.ClassFile.throws("no class file")
      %{}
  """
  @spec throws(binary()) :: %{String.t() => [String.t()]}
  def throws(bytes) do
    case parse(bytes) do
      {:ok, parsed} -> Map.new(parsed.methods, &{&1.name <> &1.descriptor, &1.throws})
      _ -> %{}
    end
  end

  defp not_within(%{place: :within}), do: :unknown
  defp not_within(%{method: method}), do: {:execution, method}

  @typedoc """
  A call of a method that `call_sites/2` looked for, with the string
  constants and static fields (such as `HttpMethod.GET`) loaded before it,
  and the class constants of its statement.
  """
  @type call_site :: %{
          call: {String.t(), String.t(), String.t()},
          strings: [String.t()],
          fields: [{String.t(), String.t(), String.t()}],
          classes: [String.t()],
          statement: [{:string, String.t()} | {:field, {String.t(), String.t(), String.t()}}],
          heuristic: boolean(),
          occurrence: non_neg_integer()
        }

  @doc """
  The calls in a method's `sequence` of the methods in `targets`, each
  given as class and method name, in bytecode order, with the string
  constants and static fields loaded before each call: its arguments, as far as they are
  constants.

  These are the constants after the call before it. If there are none, a
  constant may still be an argument, with a call in between that computes
  another argument, as in `send("orders", toJson(order))`. Then the
  constants before the calls in between are taken (back to the previous
  call of a target), and the call site is marked `heuristic`, because they
  may belong to the calls in between. Boxing calls (`Long.valueOf` and the
  like) do not count as calls in between.

  `occurrence` counts the calls of the same method before this one in the
  method (from 0), so that the call site can be found among the `call`
  nodes of the method's control flow (`SdmapJavaArchive.ControlFlow`), which
  holds its line.

  `statement` holds all string constants and field reads of the call's
  statement, in order, as far as the bytecode shows it: those since the
  last call before it that returns nothing (other than a constructor) or
  the previous call of a target. Its first entry is the first argument
  that is a constant or a field, as in `send("orders", key(order),
  "text")` or `send(this.topic, "text")`. `classes` holds the class
  constants of the statement, in order, as in `find(Owner.class,
  owner.getId())`; they do not change the other fields.

      iex> method = %{sequence: [
      ...>   {:string, "sending"}, {:call, {"org.slf4j.Logger", "info", "(Ljava/lang/String;)V"}},
      ...>   {:string, "orders"}, {:call, {"com.x.Mapper", "json", "(Ljava/lang/Object;)Ljava/lang/String;"}},
      ...>   {:call, {"org.springframework.kafka.core.KafkaTemplate", "send", "(Ljava/lang/String;Ljava/lang/Object;)V"}}
      ...> ]}
      iex> [site] = SdmapJavaArchive.ClassFile.call_sites(method, [{"org.springframework.kafka.core.KafkaTemplate", "send"}])
      iex> {site.strings, site.heuristic}
      {["orders"], true}

      iex> method = %{sequence: [
      ...>   {:class, "com.x.Owner"}, {:call, {"com.x.Owner", "getId", "()Ljava/lang/Long;"}},
      ...>   {:call, {"jakarta.persistence.EntityManager", "find", "(Ljava/lang/Class;Ljava/lang/Object;)Ljava/lang/Object;"}}
      ...> ]}
      iex> [site] = SdmapJavaArchive.ClassFile.call_sites(method, [{"jakarta.persistence.EntityManager", "find"}])
      iex> {site.classes, site.strings}
      {["com.x.Owner"], []}
  """
  @boxes ~w(Boolean Byte Character Short Integer Long Float Double)

  @spec call_sites(%{:sequence => [sequence_entry()], optional(atom()) => term()}, [
          {String.t(), String.t()}
        ]) ::
          [call_site()]
  def call_sites(%{sequence: sequence}, targets) do
    targets = MapSet.new(targets)

    {sites, _since, _seen} =
      Enum.reduce(sequence, {[], [], %{}}, fn
        {:call, {"java.lang." <> boxed, "valueOf", _}}, acc when boxed in @boxes ->
          acc

        {:call, {class, name, _} = call}, {sites, since, seen} ->
          n = Map.get(seen, call, 0)
          seen = Map.put(seen, call, n + 1)

          cond do
            MapSet.member?(targets, {class, name}) ->
              {[call_site(call, since, n) | sites], [], seen}

            statement_end?(call) ->
              {sites, [:void | since], seen}

            true ->
              {sites, [:call | since], seen}
          end

        {:string, s}, {sites, since, seen} ->
          {sites, [{:string, s} | since], seen}

        {:field, f}, {sites, since, seen} ->
          {sites, [{:field, f} | since], seen}

        {:class, c}, {sites, since, seen} ->
          {sites, [{:class, c} | since], seen}

        {:lambda, _}, acc ->
          acc
      end)

    Enum.reverse(sites)
  end

  # `since` holds the constants and other calls since the previous target
  # call, last first.
  defp call_site(call, with_classes, occurrence) do
    in_statement = Enum.take_while(with_classes, &(&1 != :void))
    since = Enum.reject(with_classes, &match?({:class, _}, &1))

    {constants, heuristic} =
      case Enum.take_while(since, &constant?/1) do
        [] ->
          before = since |> Enum.drop_while(&(not constant?(&1))) |> Enum.take_while(&constant?/1)
          {before, Enum.any?(before, &match?({:string, _}, &1))}

        direct ->
          {direct, false}
      end

    constants = Enum.reverse(constants)

    statement =
      since |> Enum.take_while(&(&1 != :void)) |> Enum.reverse() |> Enum.filter(&constant?/1)

    %{
      call: call,
      strings: for({:string, s} <- constants, do: s),
      fields: for({:field, f} <- constants, do: f),
      classes: for({:class, c} <- Enum.reverse(in_statement), do: c),
      statement: statement,
      heuristic: heuristic,
      occurrence: occurrence
    }
  end

  defp constant?({kind, _}) when kind in [:string, :field], do: true
  defp constant?(_marker), do: false

  # A call that returns nothing, other than a constructor, ends a statement:
  # its result cannot be an argument of a later call.
  defp statement_end?({_class, "<init>", _descriptor}), do: false
  defp statement_end?({_class, _name, descriptor}), do: String.ends_with?(descriptor, ")V")

  ## Constant pool

  defp constant_pool(rest, index, count, pool) when index >= count, do: {pool, rest}

  defp constant_pool(<<tag, rest::binary>>, index, count, pool) do
    {entry, slots, rest} = constant(tag, rest)
    constant_pool(rest, index + slots, count, Map.put(pool, index, entry))
  end

  defp constant(1, <<len::16, bytes::binary-size(len), rest::binary>>) do
    case ModifiedUtf8.decode(bytes) do
      {:ok, string} -> {{:utf8, string}, 1, rest}
      {:error, reason} -> fail(reason)
    end
  end

  defp constant(3, <<v::32-signed, rest::binary>>), do: {{:int, v}, 1, rest}
  defp constant(4, <<v::binary-size(4), rest::binary>>), do: {{:float, v}, 1, rest}
  defp constant(5, <<v::64-signed, rest::binary>>), do: {{:long, v}, 2, rest}
  defp constant(6, <<v::binary-size(8), rest::binary>>), do: {{:double, v}, 2, rest}
  defp constant(7, <<i::16, rest::binary>>), do: {{:class, i}, 1, rest}
  defp constant(8, <<i::16, rest::binary>>), do: {{:string, i}, 1, rest}

  defp constant(t, <<c::16, nt::16, rest::binary>>) when t in 9..11,
    do: {{:member, c, nt}, 1, rest}

  defp constant(12, <<n::16, d::16, rest::binary>>), do: {{:name_and_type, n, d}, 1, rest}
  defp constant(15, <<kind, ref::16, rest::binary>>), do: {{:method_handle, kind, ref}, 1, rest}
  defp constant(16, <<d::16, rest::binary>>), do: {{:method_type, d}, 1, rest}
  defp constant(17, <<_::16, _::16, rest::binary>>), do: {:dynamic, 1, rest}
  defp constant(18, <<bsm::16, nt::16, rest::binary>>), do: {{:invokedynamic, bsm, nt}, 1, rest}
  defp constant(19, <<n::16, rest::binary>>), do: {{:module, n}, 1, rest}
  defp constant(20, <<n::16, rest::binary>>), do: {{:package, n}, 1, rest}
  defp constant(_tag, _rest), do: fail(:invalid_constant)

  defp utf8(pool, i) do
    case Map.fetch(pool, i) do
      {:ok, {:utf8, s}} -> s
      _ -> fail(:invalid_constant_reference)
    end
  end

  defp class_ref(pool, i) do
    case Map.fetch(pool, i) do
      {:ok, {:class, n}} -> utf8(pool, n)
      _ -> fail(:invalid_constant_reference)
    end
  end

  defp member_class("[" <> _), do: "java.lang.Object"
  defp member_class(internal), do: Descriptor.class_name(internal)

  # The class itself, its superclass or an interface: a class, never an
  # array, so that the class always has a name.
  defp declared_class(pool, i) do
    case class_ref(pool, i) do
      "[" <> _ -> fail(:invalid_constant_reference)
      internal -> Descriptor.class_name(internal)
    end
  end

  # A field or method reference: {class, name, descriptor}. A method of an
  # array (such as `clone()`) is one of java.lang.Object, as the JVM
  # resolves it.
  defp member_ref(pool, i) do
    with {:ok, {:member, c, nt}} <- Map.fetch(pool, i),
         {:ok, {:name_and_type, n, d}} <- Map.fetch(pool, nt) do
      {member_class(class_ref(pool, c)), utf8(pool, n), utf8(pool, d)}
    else
      _ -> fail(:invalid_constant_reference)
    end
  end

  ## Class body

  defp body(bin, pool, major, options, paths, {decide, points?}) do
    raw = structure(bin, pool)

    {%{access: access, name: name, super: super, attrs: attrs} = raw, woven, own_pool} =
      unwoven(raw, pool, decide)

    %{interfaces: interfaces, fields: fields, methods: methods} = raw
    bootstrap = bootstrap_targets(Map.get(attrs, "BootstrapMethods"), pool)

    fields = Enum.map(fields, &field(&1, pool))

    points = join_points(methods, name, pool, points?)

    parsed =
      Enum.zip_with(methods, points, fn m, points ->
        places = Enum.uniq(woven_places(m, woven) ++ Enum.map(points, & &1.at))
        m |> method(pool, bootstrap, name, options, places) |> Map.put(:join_points, points)
      end)

    methods = with_paths(parsed, methods, pool, bootstrap, name, paths)

    %{
      name: name,
      major_version: major,
      kind: kind(access, super, attrs),
      access: flags(access, @class_flags),
      super: super,
      interfaces: interfaces,
      source_file: source_file(attrs, pool),
      signature: signature(attrs, pool),
      annotations: annotations_attr(attrs, pool),
      fields: fields,
      methods: methods,
      references: references(own_pool, name, fields, methods, woven),
      module: module_attr(attrs, pool),
      woven: woven
    }
  end

  # The class from its access flags on, its members and attributes not
  # read yet.
  defp structure(bin, pool) do
    {head, rest} = head(bin, pool)
    {fields, rest} = members(rest, pool)
    {methods, rest} = members(rest, pool)
    <<acount::16, rest::binary>> = rest
    {attrs, <<>>} = attributes(rest, acount, pool, [])
    Map.merge(head, %{fields: fields, methods: methods, attrs: attrs})
  end

  defp head(bin, pool) do
    <<access::16, this::16, super::16, icount::16, ifaces::binary-size(icount * 2), rest::binary>> =
      bin

    head = %{
      access: access,
      name: declared_class(pool, this),
      super: if(super == 0, do: nil, else: declared_class(pool, super)),
      interfaces: for(<<i::16 <- ifaces>>, do: declared_class(pool, i))
    }

    {head, rest}
  end

  ## Weaving

  # The class without what the compiler of AspectJ wove into it, what that
  # was, and the constants that the class had before; the class as it is, if
  # it does not hold how it was.
  defp unwoven(raw, pool, decide) do
    with {bin, constants} <- Weaving.original(raw.attrs),
         %{name: name} = was when name == raw.name <- structure(bin, pool) do
      {methods, advice, closures} =
        Weaving.unweave(raw.methods, was.methods, &woven_code(&1, pool), decide)

      {%{
         raw
         | methods: methods,
           fields: Enum.reject(raw.fields, &Weaving.helper_field?/1),
           interfaces: Enum.reject(raw.interfaces, &Weaving.marker?/1)
       }, %{advice: advice, closures: closures}, Map.filter(pool, &(elem(&1, 0) < constants))}
    else
      _ -> {raw, nil, pool}
    end
  end

  # The places of each method where AspectJ can weave advice, if asked for.
  defp join_points(methods, name, pool, true),
    do: Enum.map(methods, &Weaving.join_points(woven_code(&1, pool), name))

  defp join_points(methods, _name, _pool, false), do: Enum.map(methods, fn _ -> [] end)

  # The instructions within a method that advice is woven round.
  defp woven_places(m, %{advice: %{} = advice}) do
    for %{step: %{at: at}} <- Map.get(advice, {m.name, m.descriptor}, []), uniq: true, do: at
  end

  defp woven_places(_method, nil), do: []

  # The instructions of a method as SdmapJavaArchive.Weaving reads them,
  # the lines of the source that they are from, and where its handlers
  # start, with what each catches.
  defp woven_code(%{attrs: %{"Code" => code}}, pool) do
    <<_::32, len::32, code::binary-size(len), n::16, table::binary-size(n * 8), acount::16,
      rest::binary>> = code

    {attrs, _} = attributes(rest, acount, pool, [])
    lines = for {_, line} <- line_numbers(attrs["LineNumberTable"]), uniq: true, do: line

    handlers =
      for <<_::32, handler::16, type::16 <- table>>,
        uniq: true,
        do: {handler, catch_type(pool, type)}

    %{code: woven_decode(code, 0, pool, []), lines: lines, handlers: handlers}
  end

  defp woven_code(_method, _pool), do: %{code: [], lines: [], handlers: []}

  defp woven_decode(<<>>, _pc, _pool, acc), do: Enum.reverse(acc)

  defp woven_decode(<<op, _::binary>> = here, pc, pool, acc) do
    len = instruction_length(op, here, pc)
    instruction = {pc, len, woven_instruction(here, pc, pool)}
    woven_decode(skip(here, len), pc + len, pool, [instruction | acc])
  end

  @calls %{0xB7 => :special, 0xB8 => :static}

  defp woven_instruction(<<op, i::16, _::binary>>, _pc, pool) when op in 0xB6..0xB9,
    do: {:call, member_ref(pool, i), @calls[op] || :object}

  defp woven_instruction(<<op, i::16, _::binary>>, _pc, pool) when op in [0xB2, 0xB3],
    do: {:static, member_ref(pool, i), if(op == 0xB2, do: :get, else: :set)}

  defp woven_instruction(<<op, i::16, _::binary>>, _pc, pool) when op in [0xB4, 0xB5],
    do: {:field, member_ref(pool, i), if(op == 0xB4, do: :get, else: :set)}

  defp woven_instruction(<<0xBB, i::16, _::binary>>, _pc, pool),
    do: {:new, pool |> class_ref(i) |> Descriptor.class_name()}

  defp woven_instruction(<<op, by::16-signed, _::binary>>, pc, _pool)
       when op in 0x99..0xA6 or op in [0xC6, 0xC7],
       do: {:jump, pc + by}

  defp woven_instruction(<<0xC1, _::binary>>, _pc, _pool), do: :test

  # Constants, local variables, the stack, casts and arrays of arguments.
  defp woven_instruction(<<op, _::binary>>, _pc, _pool)
       when op in 0x00..0x2D or op in 0x36..0x4E or op in 0x57..0x5F or op in [0x53, 0xBD, 0xC0],
       do: :move

  defp woven_instruction(<<op, _::binary>>, _pc, _pool)
       when op in [0xA7, 0xBF, 0xC8] or op in 0xAC..0xB1, do: :end

  defp woven_instruction(_here, _pc, _pool), do: :own

  # The Module attribute (JVM specification 4.7.25) of a module-info.class.
  # Opens, uses and provides are not read.
  defp module_attr(attrs, pool) do
    case Map.fetch(attrs, "Module") do
      {:ok, <<name::16, _flags::16, _version::16, rcount::16, rest::binary>>} ->
        {requires, rest} = module_requires(rest, rcount, pool, [])
        <<ecount::16, rest::binary>> = rest
        exports = module_exports(rest, ecount, pool, [])
        %{name: module_ref(pool, name), exports: exports, requires: requires}

      {:ok, _} ->
        fail(:invalid_module_attribute)

      :error ->
        nil
    end
  end

  defp module_requires(rest, 0, _pool, acc), do: {Enum.reverse(acc), rest}

  defp module_requires(<<m::16, _flags::16, _version::16, rest::binary>>, n, pool, acc),
    do: module_requires(rest, n - 1, pool, [module_ref(pool, m) | acc])

  defp module_exports(_rest, 0, _pool, acc), do: Enum.reverse(acc)

  defp module_exports(
         <<p::16, _flags::16, tcount::16, to::binary-size(tcount * 2), rest::binary>>,
         n,
         pool,
         acc
       ) do
    entry = %{package: package_ref(pool, p), to: for(<<m::16 <- to>>, do: module_ref(pool, m))}
    module_exports(rest, n - 1, pool, [entry | acc])
  end

  defp module_ref(pool, i) do
    case Map.fetch(pool, i) do
      {:ok, {:module, n}} -> utf8(pool, n)
      _ -> fail(:invalid_constant_reference)
    end
  end

  defp package_ref(pool, i) do
    case Map.fetch(pool, i) do
      {:ok, {:package, n}} -> pool |> utf8(n) |> String.replace("/", ".")
      _ -> fail(:invalid_constant_reference)
    end
  end

  defp kind(access, super, attrs) do
    cond do
      (access &&& 0x8000) != 0 -> "module"
      (access &&& 0x2000) != 0 -> "annotation"
      (access &&& 0x0200) != 0 -> "interface"
      (access &&& 0x4000) != 0 -> "enum"
      super == "java.lang.Record" and Map.has_key?(attrs, "Record") -> "record"
      true -> "class"
    end
  end

  defp members(<<count::16, rest::binary>>, pool), do: members(rest, count, pool, [])

  defp members(rest, 0, _pool, acc), do: {Enum.reverse(acc), rest}

  defp members(<<access::16, n::16, d::16, acount::16, rest::binary>>, count, pool, acc) do
    {attrs, rest} = attributes(rest, acount, pool, [])
    member = %{access: access, name: utf8(pool, n), descriptor: utf8(pool, d), attrs: attrs}
    members(rest, count - 1, pool, [member | acc])
  end

  # Attributes by name. Repeated attributes are a format error, except for
  # unknown ones, which are ignored.
  defp attributes(rest, 0, _pool, acc), do: {Map.new(acc), rest}

  defp attributes(<<n::16, len::32, info::binary-size(len), rest::binary>>, count, pool, acc) do
    attributes(rest, count - 1, pool, [{utf8(pool, n), info} | acc])
  end

  defp field(m, pool) do
    %{
      name: m.name,
      descriptor: m.descriptor,
      access: flags(m.access, @field_flags),
      annotations: annotations_attr(m.attrs, pool),
      signature: member_signature(m.attrs, pool, &Signature.field/1)
    }
  end

  defp method(m, pool, bootstrap, class, options, places) do
    {control_flow?, targets, copies?, address_targets, text_flow?} = options
    access = flags(m.access, @method_flags)

    addresses = addresses(m, pool, bootstrap, address_targets, "static" in access)

    {copies, parameter_fields} =
      case Map.fetch(m.attrs, "Code") do
        {:ok, code} when copies? ->
          code |> copy_instructions(pool) |> Copies.scan(class, m.descriptor, "static" in access)

        _ ->
          {[], []}
      end

    arguments =
      case Map.fetch(m.attrs, "Code") do
        {:ok, code} -> arguments(code, {pool, bootstrap}, class, m, "static" in access, targets)
        :error -> []
      end

    control_flow =
      case Map.fetch(m.attrs, "Code") do
        {:ok, code} when control_flow? ->
          control_flow(code, pool, bootstrap, {class, m.descriptor, "static" in access}, places)

        _ ->
          nil
      end

    {calls, call_order, invocations, strings, sequence, lambdas, property, chain} =
      case Map.fetch(m.attrs, "Code") do
        {:ok, code} ->
          {calls, call_order, invocations, strings, sequence, lambdas} =
            code(code, pool, bootstrap)

          {calls, call_order, invocations, strings, sequence, lambdas,
           accessor(code, pool, class, m, access), chain(code, pool, class, m, access)}

        :error ->
          {[], [], [], [], [], [], nil, nil}
      end

    %{
      name: m.name,
      descriptor: m.descriptor,
      access: access,
      annotations: annotations_attr(m.attrs, pool),
      parameter_annotations: parameter_annotations(m.attrs, pool),
      calls: calls,
      call_order: call_order,
      invocations: invocations,
      strings: strings,
      sequence: sequence,
      lambdas: lambdas,
      classes: class_constants(sequence),
      control_flow: control_flow,
      property: property,
      chain: chain,
      arguments: arguments,
      copies: copies,
      parameter_fields: parameter_fields,
      addresses: addresses,
      address_references: address_references(lambdas, address_targets),
      paths: nil,
      text_flow: text_flow(text_flow?, m, pool, bootstrap),
      signature: member_signature(m.attrs, pool, &Signature.method/1),
      parameter_names: parameter_names(m, access, pool),
      throws: throws(m.attrs, pool)
    }
  end

  defp address_references(lambdas, targets),
    do: for({{c, n, _} = ref, _} <- lambdas, {c, n} in targets, uniq: true, do: ref)

  defp addresses(m, pool, bootstrap, targets, static?) do
    case Map.fetch(m.attrs, "Code") do
      {:ok, code} ->
        if MapSet.size(targets) == 0,
          do: [],
          else:
            code
            |> address_instructions(pool, bootstrap)
            |> Addresses.scan(targets, m.descriptor, static?)

      :error ->
        []
    end
  end

  defp member_signature(attrs, pool, read) do
    with {:ok, <<i::16>>} <- Map.fetch(attrs, "Signature"),
         {:ok, signature} <- read.(utf8(pool, i)) do
      signature
    else
      _ -> nil
    end
  end

  # The exceptions that a method declares to throw, as in its code.
  defp throws(attrs, pool) do
    case Map.fetch(attrs, "Exceptions") do
      {:ok, <<count::16, classes::binary-size(count * 2)>>} ->
        for <<i::16 <- classes>>, do: declared_class(pool, i)

      _ ->
        []
    end
  end

  # The names of a method's parameters: from MethodParameters, else from
  # the local variables that hold them from the start of its code.
  defp parameter_names(m, access, pool) do
    case Descriptor.method(m.descriptor) do
      {:ok, {params, _}} ->
        names =
          method_parameters(Map.get(m.attrs, "MethodParameters"), pool) ||
            code_parameters(Map.get(m.attrs, "Code"), params, "static" in access, pool)

        if is_list(names) and length(names) == length(params) and params != [] and
             Enum.all?(names, &(is_binary(&1) and &1 != "")),
           do: names

      :error ->
        nil
    end
  end

  # Names are optional facts: a malformed or missing table gives none,
  # never an error for the class.
  defp method_parameters(<<count, entries::binary-size(count * 4)>>, pool) do
    for <<name::16, _access::16 <- entries>>, do: pool_text(pool, name)
  end

  defp method_parameters(_attr, _pool), do: nil

  defp code_parameters(
         <<_stack::16, _locals::16, len::32, _code::binary-size(len), n::16,
           _table::binary-size(n * 8), acount::16, rest::binary>>,
         params,
         static?,
         pool
       ) do
    at_start =
      for {0, _length, name, slot} <- local_table(rest, acount, pool),
          is_binary(name),
          into: %{},
          do: {slot, name}

    {names, _} =
      Enum.map_reduce(params, if(static?, do: 0, else: 1), fn type, slot ->
        {Map.get(at_start, slot), slot + if(type in ["long", "double"], do: 2, else: 1)}
      end)

    names
  end

  defp code_parameters(_code, _params, _static?, _pool), do: nil

  # The entries of the LocalVariableTable among the attributes of a
  # method's code, as `{start, length, name, slot}`; none if malformed.
  defp local_table(_rest, 0, _pool), do: []

  defp local_table(<<n::16, len::32, info::binary-size(len), rest::binary>>, count, pool) do
    with "LocalVariableTable" <- pool_text(pool, n),
         <<entries::16, table::binary-size(entries * 10)>> <- info do
      for <<start::16, length::16, name::16, _type::16, slot::16 <- table>>,
        do: {start, length, pool_text(pool, name), slot}
    else
      _ -> local_table(rest, count - 1, pool)
    end
  end

  defp local_table(_rest, _count, _pool), do: []

  defp pool_text(pool, i) do
    case Map.get(pool, i) do
      {:utf8, s} -> s
      _ -> nil
    end
  end

  # A plain getter: aload_0; getfield <own field>; <type>return. A plain
  # setter: aload_0; <type>load_1; putfield <own field>; return. Constructors
  # and static methods are never accessors.
  @returns %{0xAC => ~w(I Z B C S), 0xAD => ~w(J), 0xAE => ~w(F), 0xAF => ~w(D), 0xB0 => ~w(L [)}
  @loads %{0x1B => ~w(I Z B C S), 0x1F => ~w(J), 0x23 => ~w(F), 0x27 => ~w(D), 0x2B => ~w(L [)}

  defp accessor(_code, _pool, _class, %{name: "<" <> _}, _access), do: nil

  defp accessor(code, pool, class, m, access) do
    if "static" in access, do: nil, else: plain_accessor(code, pool, class, m.descriptor)
  end

  defp plain_accessor(
         <<_stack::16, _locals::16, 5::32, 0x2A, 0xB4, i::16, ret, _::binary>>,
         pool,
         class,
         descriptor
       )
       when is_map_key(@returns, ret) do
    with {^class, field, type} <- member_ref(pool, i),
         true <- descriptor == "()" <> type and type_fits?(type, @returns[ret]) do
      {:read, field}
    else
      _ -> nil
    end
  end

  defp plain_accessor(
         <<_stack::16, _locals::16, 6::32, 0x2A, load, 0xB5, i::16, 0xB1, _::binary>>,
         pool,
         class,
         descriptor
       )
       when is_map_key(@loads, load) do
    with {^class, field, type} <- member_ref(pool, i),
         true <- descriptor == "(" <> type <> ")V" and type_fits?(type, @loads[load]) do
      {:write, field}
    else
      _ -> nil
    end
  end

  defp plain_accessor(
         <<_stack::16, _locals::16, 7::32, 0x2A, load, 0xB5, i::16, 0x2A, 0xB0, _::binary>>,
         pool,
         class,
         descriptor
       )
       when is_map_key(@loads, load) do
    own = "L" <> String.replace(class, ".", "/") <> ";"

    with {^class, field, type} <- member_ref(pool, i),
         true <- descriptor == "(" <> type <> ")" <> own and type_fits?(type, @loads[load]) do
      {:fluent, field}
    else
      _ -> nil
    end
  end

  defp plain_accessor(_code, _pool, _class, _descriptor), do: nil

  # Methods that return the object itself, by their whole bytecode (see
  # the module documentation). Constructors and static methods are none.
  defp chain(_code, _pool, _class, %{name: "<" <> _}, _access), do: nil

  defp chain(code, pool, class, m, access) do
    if "static" in access, do: nil, else: chain_shape(code, pool, class, m.descriptor)
  end

  # return this;
  defp chain_shape(<<_::32, 2::32, 0x2A, 0xB0, _::binary>>, _pool, _class, "()L" <> _),
    do: :self

  # return this.self();
  defp chain_shape(<<_::32, 5::32, 0x2A, 0xB6, j::16, 0xB0, _::binary>>, pool, class, "()L" <> _) do
    case own_self(pool, j, class) do
      {:ok, self} -> {:self, self}
      :error -> nil
    end
  end

  # this.field = value; return this.self();
  defp chain_shape(
         <<_::32, 10::32, 0x2A, load, 0xB5, i::16, 0x2A, 0xB6, j::16, 0xB0, _::binary>>,
         pool,
         class,
         descriptor
       )
       when is_map_key(@loads, load) do
    with {^class, field, type} <- member_ref(pool, i),
         true <- returns_own?(descriptor, "(" <> type <> ")", class),
         true <- type_fits?(type, @loads[load]),
         {:ok, self} <- own_self(pool, j, class) do
      {:set, field, self}
    else
      _ -> nil
    end
  end

  # if (this.field == null) this.field = new C(); this.field.add(value); return this;
  defp chain_shape(
         <<_::32, 29::32, 0x2A, 0xB4, i::16, 0xC7, 14::16, 0x2A, 0xBB, c::16, 0x59, 0xB7,
           init::16, 0xB5, i2::16, 0x2A, 0xB4, i3::16, 0x2B, 0xB6, add::16, 0x57, 0x2A, 0xB0,
           _::binary>>,
         pool,
         class,
         descriptor
       ) do
    made = Descriptor.class_name(class_ref(pool, c))

    with {^made, "<init>", "()V"} <- member_ref(pool, init),
         true <-
           member_ref(pool, i2) == member_ref(pool, i) and
             member_ref(pool, i3) == member_ref(pool, i),
         do: adder(pool, i, add, class, descriptor),
         else: (_ -> nil)
  end

  # this.field.add(value); return this;
  defp chain_shape(
         <<_::32, 10::32, 0x2A, 0xB4, i::16, 0x2B, 0xB6, add::16, 0x57, 0x2A, 0xB0, _::binary>>,
         pool,
         class,
         descriptor
       ),
       do: adder(pool, i, add, class, descriptor)

  defp chain_shape(
         <<_::32, 12::32, 0x2A, 0xB4, i::16, 0x2B, 0xB9, add::16, 2, 0, 0x57, 0x2A, 0xB0,
           _::binary>>,
         pool,
         class,
         descriptor
       ),
       do: adder(pool, i, add, class, descriptor)

  defp chain_shape(_code, _pool, _class, _descriptor), do: nil

  # A method that adds its one object parameter to a collection of the
  # JDK in a field of its own class, and returns its own class.
  defp adder(pool, i, add, class, descriptor) do
    with {^class, field, "L" <> _} <- member_ref(pool, i),
         {"java.util." <> _, "add", "(Ljava/lang/Object;)Z"} <- member_ref(pool, add),
         true <- Regex.match?(~r/^\(L[^;]+;\)/, descriptor),
         true <- returns_own?(descriptor, nil, class) do
      {:add, field}
    else
      _ -> nil
    end
  end

  # A method of the own class without parameters that returns an object.
  defp own_self(pool, j, class) do
    case member_ref(pool, j) do
      {^class, _, "()L" <> _} = self -> {:ok, self}
      _ -> :error
    end
  end

  # Whether a descriptor returns the own class, with the given parameters
  # (any, if nil).
  defp returns_own?(descriptor, params, class) do
    own = "L" <> String.replace(class, ".", "/") <> ";"

    String.ends_with?(descriptor, ")" <> own) and
      (params == nil or descriptor == params <> own)
  end

  defp type_fits?(type, kinds), do: String.first(type) in kinds

  defp flags(access, table),
    do: for({bit, name} <- table, (access &&& bit) != 0, do: name) |> Enum.sort()

  defp source_file(attrs, pool) do
    case Map.fetch(attrs, "SourceFile") do
      {:ok, <<i::16>>} -> utf8(pool, i)
      _ -> nil
    end
  end

  defp signature(attrs, pool) do
    with {:ok, <<i::16>>} <- Map.fetch(attrs, "Signature"),
         {:ok, signature} <- Signature.class(utf8(pool, i)) do
      signature
    else
      _ -> nil
    end
  end

  # Every class the class names: class constants, and the types in the
  # descriptors of its fields, methods and calls. Without the class itself.
  # Of the constants that weaving added, only the classes count that the
  # code still calls.
  defp references(pool, name, fields, methods, woven) do
    consts =
      for {_, {:class, n}} <- pool,
          class = Descriptor.class_name(utf8(pool, n)),
          class != nil,
          do: class

    consts =
      if woven, do: for(m <- methods, {c, _, _} <- m.calls, do: c) ++ consts, else: consts

    descriptors =
      Enum.map(fields, & &1.descriptor) ++
        Enum.map(methods, & &1.descriptor) ++
        for m <- methods, {_, _, d} <- m.calls, do: d

    (consts ++ Enum.flat_map(descriptors, &Descriptor.classes/1))
    |> Enum.reject(&(&1 == name))
    |> Enum.sort()
    |> Enum.dedup()
  end

  ## Annotations

  defp annotations_attr(attrs, pool) do
    for key <- ["RuntimeVisibleAnnotations", "RuntimeInvisibleAnnotations"],
        {:ok, bin} <- [Map.fetch(attrs, key)],
        annotation <- annotation_list(bin, pool),
        do: annotation
  end

  defp parameter_annotations(attrs, pool) do
    lists =
      for key <- ["RuntimeVisibleParameterAnnotations", "RuntimeInvisibleParameterAnnotations"],
          {:ok, <<count, rest::binary>>} <- [Map.fetch(attrs, key)] do
        {lists, <<>>} = repeat(rest, count, &annotations(&1, pool))
        lists
      end

    case lists do
      [] -> []
      [one] -> one
      [a, b] -> zip_longest(a, b)
    end
  end

  defp zip_longest([a | as], [b | bs]), do: [a ++ b | zip_longest(as, bs)]
  defp zip_longest(as, []), do: as
  defp zip_longest([], bs), do: bs

  defp annotation_list(bin, pool) do
    {list, <<>>} = annotations(bin, pool)
    list
  end

  defp annotations(<<count::16, rest::binary>>, pool),
    do: repeat(rest, count, &annotation(&1, pool, 0))

  defp annotation(_bin, _pool, depth) when depth > @max_depth, do: fail(:annotation_too_deep)

  defp annotation(<<type::16, count::16, rest::binary>>, pool, depth) do
    {pairs, rest} =
      repeat(rest, count, fn <<n::16, rest::binary>> ->
        {value, rest} = element_value(rest, pool, depth + 1)
        {{utf8(pool, n), value}, rest}
      end)

    type = pool |> utf8(type) |> descriptor_type()
    {%{"type" => type, "values" => Map.new(pairs)}, rest}
  end

  defp element_value(<<tag, i::16, rest::binary>>, pool, _depth) when tag in ~c"BISZCJ" do
    value =
      case {tag, Map.fetch(pool, i)} do
        {?Z, {:ok, {:int, v}}} -> v != 0
        {?C, {:ok, {:int, v}}} -> <<v::utf8>>
        {?J, {:ok, {:long, v}}} -> json_int(v)
        {_, {:ok, {:int, v}}} when tag in ~c"BIS" -> v
        _ -> fail(:invalid_annotation)
      end

    {value, rest}
  end

  defp element_value(<<tag, i::16, rest::binary>>, pool, _depth) when tag in ~c"FD" do
    value =
      case Map.fetch(pool, i) do
        {:ok, {:float, <<f::float-32>>}} when tag == ?F -> float_string(short_float(f))
        {:ok, {:double, <<f::float-64>>}} when tag == ?D -> float_string(f)
        {:ok, {kind, _}} when kind in [:float, :double] -> "NaN or Infinity"
        _ -> fail(:invalid_annotation)
      end

    {value, rest}
  end

  defp element_value(<<?s, i::16, rest::binary>>, pool, _depth), do: {utf8(pool, i), rest}

  defp element_value(<<?e, t::16, c::16, rest::binary>>, pool, _depth),
    do: {%{"enum" => descriptor_type(utf8(pool, t)), "constant" => utf8(pool, c)}, rest}

  defp element_value(<<?c, i::16, rest::binary>>, pool, _depth),
    do: {%{"class" => descriptor_type(utf8(pool, i))}, rest}

  defp element_value(<<?@, rest::binary>>, pool, depth), do: annotation(rest, pool, depth)

  defp element_value(<<?[, count::16, rest::binary>>, pool, depth),
    do: repeat(rest, count, &element_value(&1, pool, depth + 1))

  defp element_value(_bin, _pool, _depth), do: fail(:invalid_annotation)

  defp descriptor_type(descriptor) do
    case Descriptor.field(descriptor) do
      {:ok, type} -> type
      :error -> fail(:invalid_descriptor)
    end
  end

  # Map values allow no floats and integers only up to 2^53 - 1.
  defp json_int(v) when abs(v) <= 9_007_199_254_740_991, do: v
  defp json_int(v), do: Integer.to_string(v)

  defp float_string(f), do: :erlang.float_to_binary(f, [:short])

  # A number of 32 bits with only the digits that tell it from others: 0.1,
  # not 0.10000000149011612.
  defp short_float(f) do
    Enum.find_value(1..8, f, fn digits ->
      short = f |> :erlang.float_to_binary(scientific: digits) |> :erlang.binary_to_float()
      if <<short::float-32>> == <<f::float-32>>, do: short
    end)
  end

  defp repeat(rest, count, fun), do: repeat(rest, count, fun, [])
  defp repeat(rest, 0, _fun, acc), do: {Enum.reverse(acc), rest}

  defp repeat(rest, count, fun, acc) do
    {item, rest} = fun.(rest)
    repeat(rest, count - 1, fun, [item | acc])
  end

  ## Bytecode

  # For each bootstrap method, the methods its arguments point to through
  # method handles, which is how lambdas and method references name their
  # target, each with the kind of invocation of its handle; and, for
  # LambdaMetafactory, the descriptor of the interface method that the
  # lambda implements (its first argument, `samMethodType`).
  defp bootstrap_targets(nil, _pool), do: %{}

  defp bootstrap_targets(<<count::16, rest::binary>>, pool) do
    {entries, _} =
      repeat(rest, count, fn <<ref::16, n::16, args::binary-size(n * 2), rest::binary>> ->
        args = for <<a::16 <- args>>, do: a

        targets =
          for a <- args,
              {:ok, {:method_handle, kind, ref}} <- [Map.fetch(pool, a)],
              kind in 5..9,
              do: {member_ref(pool, ref), handle_kind(kind)}

        {%{
           targets: targets,
           sam: sam_descriptor(pool, ref, args),
           handed: method_type(pool, Enum.at(args, 2)),
           concat: concat(pool, ref, args),
           cases: type_cases(pool, ref, args)
         }, rest}
      end)

    entries |> Enum.with_index() |> Map.new(fn {entry, i} -> {i, entry} end)
  end

  # The descriptor of the interface method that a lambda implements, if
  # the bootstrap method is LambdaMetafactory's and its first argument a
  # method type; nil otherwise.
  defp sam_descriptor(pool, bsm, [first | _]) do
    with {:ok, {:method_handle, 6, ref}} <- Map.fetch(pool, bsm),
         {"java.lang.invoke.LambdaMetafactory", name, _} when name in @metafactories <-
           member_ref(pool, ref) do
      method_type(pool, first)
    else
      _ -> nil
    end
  end

  defp sam_descriptor(_pool, _bsm, []), do: nil

  defp method_type(pool, i) do
    case Map.fetch(pool, i) do
      {:ok, {:method_type, d}} -> utf8(pool, d)
      _ -> nil
    end
  end

  # For StringConcatFactory: `{recipe, constants}`, the recipe nil for
  # `makeConcat` (every argument in order); nil for other bootstrap methods.
  defp concat(pool, bsm, args) do
    with {:ok, {:method_handle, 6, ref}} <- Map.fetch(pool, bsm),
         {"java.lang.invoke.StringConcatFactory", name, _} <- member_ref(pool, ref) do
      case {name, args} do
        {"makeConcatWithConstants", [recipe | constants]} ->
          {string_value(pool, recipe), Enum.map(constants, &constant_value(pool, &1))}

        {"makeConcat", _} ->
          {nil, []}

        _ ->
          nil
      end
    else
      _ -> nil
    end
  end

  # For the switches of SwitchBootstraps on types and enums, the label of
  # each case: the type as the source names it, a text, a number or a
  # constant of the enum, nil where it is another one; else nil.
  defp type_cases(pool, bsm, args) do
    with {:ok, {:method_handle, 6, ref}} <- Map.fetch(pool, bsm),
         {"java.lang.runtime.SwitchBootstraps", name, _} <- member_ref(pool, ref) do
      Enum.map(args, &type_case(pool, pool[&1], &1, name))
    else
      _ -> nil
    end
  end

  defp type_case(pool, {:class, _}, i, _name),
    do: pool |> class_ref(i) |> Descriptor.class_name() |> String.split([".", "$"]) |> List.last()

  defp type_case(pool, {:string, s}, _i, "enumSwitch"), do: utf8(pool, s)

  defp type_case(pool, {kind, _}, i, _name) when kind in [:string, :int],
    do: pool |> number_constant(i) |> elem(1)

  defp type_case(_pool, _constant, _i, _name), do: nil

  defp string_value(pool, i) do
    case Map.fetch(pool, i) do
      {:ok, {:string, s}} -> utf8(pool, s)
      _ -> nil
    end
  end

  defp constant_value(pool, i) do
    case Map.fetch(pool, i) do
      {:ok, {:string, s}} -> utf8(pool, s)
      {:ok, {kind, v}} when kind in [:int, :long] -> v
      _ -> nil
    end
  end

  defp handle_kind(5), do: :virtual
  defp handle_kind(6), do: :static
  defp handle_kind(9), do: :interface
  defp handle_kind(_special), do: :special

  defp code(
         <<_stack::16, _locals::16, len::32, code::binary-size(len), _::binary>>,
         pool,
         bootstrap
       ) do
    # The scan collects entries last first; calls with their kind.
    {invocations, strings, sequence} = scan(code, 0, pool, bootstrap, {[], [], []})
    invocations = Enum.reverse(invocations)
    calls = Enum.map(invocations, &elem(&1, 0))

    {calls |> Enum.sort() |> Enum.dedup(), Enum.uniq(calls), Enum.uniq(invocations),
     strings |> Enum.sort() |> Enum.dedup(), Enum.reverse(sequence),
     code |> scan_lambdas(0, pool, bootstrap, []) |> Enum.reverse() |> Enum.uniq()}
  end

  # The lambdas and method references that the code creates (see
  # lambda_implementation/3), last first.
  defp scan_lambdas(<<>>, _pc, _pool, _bootstrap, acc), do: acc

  defp scan_lambdas(<<op, _::binary>> = here, pc, pool, bootstrap, acc) do
    len = instruction_length(op, here, pc)
    if len > byte_size(here), do: fail(:invalid_bytecode)

    acc =
      case here do
        <<0xBA, i::16, _::binary>> -> lambda_implementation(pool, i, bootstrap) ++ acc
        _ -> acc
      end

    scan_lambdas(binary_part(here, len, byte_size(here) - len), pc + len, pool, bootstrap, acc)
  end

  defp scan(<<>>, _pc, _pool, _bootstrap, acc), do: acc

  defp scan(<<op, _::binary>> = here, pc, pool, bootstrap, {calls, strings, seq}) do
    len = instruction_length(op, here, pc)

    acc = step(here, pool, bootstrap, {calls, strings, seq})

    if len > byte_size(here), do: fail(:invalid_bytecode)
    rest = binary_part(here, len, byte_size(here) - len)
    scan(rest, pc + len, pool, bootstrap, acc)
  end

  # Records what one instruction contributes to the calls, strings and sequence.
  defp step(here, pool, bootstrap, {calls, strings, seq}) do
    case here do
      <<op, i::16, _::binary>> when op in [0xB2, 0xB4] ->
        field(op, member_ref(pool, i), {calls, strings, seq})

      <<op, i::16, _::binary>> when op in 0xB6..0xB9 ->
        ref = member_ref(pool, i)
        {[{ref, invoke_kind(op)} | calls], strings, [{:call, ref} | seq]}

      <<0xBA, i::16, _::binary>> ->
        targets = Enum.reverse(lambda_targets(pool, i, bootstrap))
        {targets ++ calls, strings, Enum.map(targets, &{:lambda, elem(&1, 0)}) ++ seq}

      <<0x12, i, _::binary>> ->
        string(pool, i, {calls, strings, seq})

      <<0x13, i::16, _::binary>> ->
        string(pool, i, {calls, strings, seq})

      _ ->
        {calls, strings, seq}
    end
  end

  defp invoke_kind(0xB6), do: :virtual
  defp invoke_kind(0xB7), do: :special
  defp invoke_kind(0xB8), do: :static
  defp invoke_kind(0xB9), do: :interface

  # Every static field read counts, instance field reads only of strings.
  defp field(0xB2, ref, {calls, strings, seq}), do: {calls, strings, [{:field, ref} | seq]}

  defp field(0xB4, {_, _, "Ljava/lang/String;"} = ref, {calls, strings, seq}),
    do: {calls, strings, [{:field, ref} | seq]}

  defp field(0xB4, _ref, acc), do: acc

  ## Argument types

  # The types of the last arguments of calls of `targets` in the Code
  # attribute (see `t:argument/0`). One pass over the instructions holds
  # the type that the previous instruction pushed (`top`) and the types
  # stored in local variables; jumps are not followed.
  defp arguments(code, constants, class, m, static?, targets) do
    if MapSet.size(targets) == 0,
      do: [],
      else: scan_arguments(code, constants, class, m.descriptor, static?, targets)
  end

  defp scan_arguments(
         <<_stack::16, _locals::16, len::32, code::binary-size(len), n::16,
           _table::binary-size(n * 8), acount::16, rest::binary>>,
         {pool, bootstrap},
         class,
         descriptor,
         static?,
         targets
       ) do
    {attrs, _} = attributes(rest, acount, pool, [])

    ctx = %{
      pool: pool,
      bootstrap: bootstrap,
      targets: targets,
      params: parameter_slots(class, descriptor, static?),
      variables: local_variables(Map.get(attrs, "LocalVariableTable"), pool)
    }

    state = %{top: nil, locals: %{}, seen: %{}, found: []}
    argument_scan(code, 0, ctx, state).found |> Enum.reverse()
  end

  defp scan_arguments(_code, _constants, _class, _descriptor, _static?, _targets),
    do: fail(:invalid_bytecode)

  # The declared types of the parameters by slot (`this` in slot 0 of an
  # instance method); `long` and `double` take two slots.
  defp parameter_slots(class, descriptor, static?) do
    first = if static?, do: %{}, else: %{0 => {:declared, class}}
    start = if static?, do: 0, else: 1

    descriptor
    |> parameter_descriptors()
    |> Enum.reduce({first, start}, fn d, {acc, slot} ->
      size = if d in ["J", "D"], do: 2, else: 1
      {put_reference(acc, slot, reference_type(d)), slot + size}
    end)
    |> elem(0)
  end

  defp put_reference(acc, _slot, nil), do: acc
  defp put_reference(acc, slot, type), do: Map.put(acc, slot, {:declared, type})

  defp parameter_descriptors("(" <> rest), do: parameter_descriptors(rest, [])
  defp parameter_descriptors(_), do: []

  defp parameter_descriptors(")" <> _, acc), do: Enum.reverse(acc)

  defp parameter_descriptors(rest, acc) do
    case one_descriptor(rest) do
      {d, rest} -> parameter_descriptors(rest, [d | acc])
      nil -> Enum.reverse(acc)
    end
  end

  defp one_descriptor("[" <> rest) do
    case one_descriptor(rest) do
      {d, rest} -> {"[" <> d, rest}
      nil -> nil
    end
  end

  defp one_descriptor("L" <> rest) do
    case String.split(rest, ";", parts: 2) do
      [name, rest] -> {"L" <> name <> ";", rest}
      _ -> nil
    end
  end

  defp one_descriptor(<<c, rest::binary>>) when c in ~c"BCDFIJSZ", do: {<<c>>, rest}
  defp one_descriptor(_), do: nil

  # The class of a reference type descriptor (an array: its element
  # class), or nil for primitives and arrays of primitives.
  defp reference_type("L" <> _ = d), do: d |> Descriptor.classes() |> List.first()
  defp reference_type("[" <> _ = d), do: d |> Descriptor.classes() |> List.first()
  defp reference_type(_), do: nil

  defp return_type(descriptor) do
    case String.split(descriptor, ")", parts: 2) do
      [_, "L" <> _ = d] -> reference_type(d)
      _ -> nil
    end
  end

  defp argument_scan(<<>>, _pc, _ctx, state), do: state

  defp argument_scan(<<op, _::binary>> = here, pc, ctx, state) do
    len = instruction_length(op, here, pc)
    if len > byte_size(here), do: fail(:invalid_bytecode)
    state = argument_step(here, pc, ctx, state)
    argument_scan(skip(here, len), pc + len, ctx, state)
  end

  defp argument_step(here, pc, ctx, state) do
    case variable(here) do
      {:load, slot} -> push(state, load(ctx, state, slot, pc))
      {:store, slot} -> store(state, slot)
      nil -> value_step(here, ctx, state)
    end
  end

  # Loads and stores of references (aload, astore), also wide.
  defp variable(<<op, _::binary>>) when op in 0x2A..0x2D, do: {:load, op - 0x2A}
  defp variable(<<0x19, i, _::binary>>), do: {:load, i}
  defp variable(<<0xC4, 0x19, i::16, _::binary>>), do: {:load, i}
  defp variable(<<op, _::binary>>) when op in 0x4B..0x4E, do: {:store, op - 0x4B}
  defp variable(<<0x3A, i, _::binary>>), do: {:store, i}
  defp variable(<<0xC4, 0x3A, i::16, _::binary>>), do: {:store, i}
  defp variable(_here), do: nil

  defp value_step(here, ctx, state) do
    case here do
      <<0x59, _::binary>> ->
        state

      <<0xC0, i::16, _::binary>> ->
        push(state, declared(Descriptor.class_name(class_ref(ctx.pool, i))))

      <<op, i::16, _::binary>> when op in [0xB2, 0xB4] ->
        push(state, field_type(ctx.pool, i))

      <<op, i::16, _::binary>> when op in 0xB6..0xB9 ->
        invoke(ctx, state, member_ref(ctx.pool, i))

      <<0xBA, i::16, _::binary>> ->
        state |> refer(ctx, i) |> push(nil)

      _ ->
        push(state, nil)
    end
  end

  # A method reference to one of the targets, with the type of what it is
  # handed: the last parameter of the interface method, with its type
  # arguments in place (the third argument of LambdaMetafactory).
  defp refer(state, ctx, i) do
    case lambda_targets(ctx.pool, i, ctx.bootstrap) do
      [{call, _kind}] ->
        {:ok, {:invokedynamic, bsm, _nt}} = Map.fetch(ctx.pool, i)
        handed = parameter_descriptors(ctx.bootstrap[bsm].handed || "")
        found(state, ctx, call, true, handed |> List.last("") |> reference_type() |> declared())

      _ ->
        state
    end
  end

  defp push(state, type), do: %{state | top: type}

  defp store(state, slot) do
    locals =
      if state.top == nil,
        do: Map.delete(state.locals, slot),
        else: Map.put(state.locals, slot, state.top)

    %{state | top: nil, locals: locals}
  end

  # A variable: the type last stored in it, else its declared type in the
  # LocalVariableTable, else the parameter's.
  defp load(ctx, state, slot, pc) do
    state.locals[slot] || variable_type(ctx.variables, slot, pc) || ctx.params[slot]
  end

  defp variable_type(variables, slot, pc) do
    Enum.find_value(variables, fn {start, length, _name, type, s} ->
      if s == slot and pc >= start and pc < start + length, do: declared(reference_type(type))
    end)
  end

  defp declared(nil), do: nil
  defp declared(class), do: {:declared, class}

  defp field_type(pool, i) do
    {_class, _name, descriptor} = member_ref(pool, i)
    declared(reference_type(descriptor))
  end

  defp invoke(ctx, state, {class, name, descriptor} = call) do
    top = if name == "<init>", do: {:exact, class}, else: declared(return_type(descriptor))
    state |> found(ctx, call, false, state.top) |> push(top)
  end

  defp found(state, ctx, {class, name, _} = call, lambda?, type) do
    n = Map.get(state.seen, {call, lambda?}, 0)
    state = %{state | seen: Map.put(state.seen, {call, lambda?}, n + 1)}
    argument = %{call: call, occurrence: n, lambda: lambda?, type: type}

    if MapSet.member?(ctx.targets, {class, name}),
      do: %{state | found: [argument | state.found]},
      else: state
  end

  ## Copies

  # The instructions of the Code attribute as SdmapJavaArchive.Copies reads
  # them.
  defp copy_instructions(
         <<_stack::16, _locals::16, len::32, code::binary-size(len), _::binary>>,
         pool
       ),
       do: copy_decode(code, 0, pool, [])

  defp copy_instructions(_code, _pool), do: fail(:invalid_bytecode)

  defp copy_decode(<<>>, _pc, _pool, acc), do: Enum.reverse(acc)

  defp copy_decode(<<op, _::binary>> = here, pc, pool, acc) do
    len = instruction_length(op, here, pc)
    if len > byte_size(here), do: fail(:invalid_bytecode)
    copy_decode(skip(here, len), pc + len, pool, [copy_instruction(here, pool) | acc])
  end

  @invoke_kinds %{0xB6 => :virtual, 0xB7 => :special, 0xB8 => :static, 0xB9 => :interface}

  # Loads: iload…aload with an index, their short forms, and wide ones.
  defp copy_instruction(<<op, i, _::binary>>, _pool) when op in 0x15..0x19, do: {:load, i}

  defp copy_instruction(<<op, _::binary>>, _pool) when op in 0x1A..0x2D,
    do: {:load, rem(op - 0x1A, 4)}

  defp copy_instruction(<<0xC4, op, i::16, _::binary>>, _pool) when op in 0x15..0x19,
    do: {:load, i}

  # Stores: istore…astore with an index, their short forms, and wide ones.
  defp copy_instruction(<<op, i, _::binary>>, _pool) when op in 0x36..0x3A, do: {:store, i}

  defp copy_instruction(<<op, _::binary>>, _pool) when op in 0x3B..0x4E,
    do: {:store, rem(op - 0x3B, 4)}

  defp copy_instruction(<<0xC4, op, i::16, _::binary>>, _pool) when op in 0x36..0x3A,
    do: {:store, i}

  defp copy_instruction(<<0xB4, i::16, _::binary>>, pool), do: {:get, member_ref(pool, i)}
  defp copy_instruction(<<0xB5, i::16, _::binary>>, pool), do: {:put, member_ref(pool, i)}

  defp copy_instruction(<<op, i::16, _::binary>>, pool) when is_map_key(@invoke_kinds, op),
    do: {:invoke, member_ref(pool, i), @invoke_kinds[op]}

  defp copy_instruction(<<0xBB, i::16, _::binary>>, pool),
    do: {:new, Descriptor.class_name(class_ref(pool, i))}

  defp copy_instruction(<<0x59, _::binary>>, _pool), do: :dup
  # checkcast, and conversions between primitive types (i2l…i2s).
  defp copy_instruction(<<op, _::binary>>, _pool) when op == 0xC0 or op in 0x85..0x93, do: :cast
  # Constants (aconst_null, iconst, lconst, fconst, dconst, bipush, sipush,
  # ldc) and static field reads push a value that is not copied from an
  # object.
  defp copy_instruction(<<op, _::binary>>, _pool) when op in 0x01..0x14 or op == 0xB2, do: :push
  defp copy_instruction(_here, _pool), do: :other

  ## Addresses

  # The instructions of the Code attribute as SdmapJavaArchive.Addresses
  # reads them.
  defp address_instructions(
         <<_stack::16, _locals::16, len::32, code::binary-size(len), _::binary>>,
         pool,
         bootstrap
       ),
       do: address_decode(code, 0, pool, bootstrap, [])

  defp address_instructions(_code, _pool, _bootstrap), do: fail(:invalid_bytecode)

  defp address_decode(<<>>, _pc, _pool, _bootstrap, acc), do: Enum.reverse(acc)

  defp address_decode(<<op, _::binary>> = here, pc, pool, bootstrap, acc) do
    len = instruction_length(op, here, pc)
    if len > byte_size(here), do: fail(:invalid_bytecode)
    instr = address_instruction(here, pool, bootstrap)
    address_decode(skip(here, len), pc + len, pool, bootstrap, [instr | acc])
  end

  defp address_instruction(<<0x12, i, _::binary>>, pool, _bootstrap), do: address_ldc(pool, i)

  defp address_instruction(<<0x13, i::16, _::binary>>, pool, _bootstrap),
    do: address_ldc(pool, i)

  defp address_instruction(<<op, _::binary>>, _pool, _bootstrap) when op in 0x02..0x08,
    do: {:int, op - 0x03}

  defp address_instruction(<<0x10, v::8-signed, _::binary>>, _pool, _bootstrap), do: {:int, v}
  defp address_instruction(<<0x11, v::16-signed, _::binary>>, _pool, _bootstrap), do: {:int, v}

  defp address_instruction(<<0xB2, i::16, _::binary>>, pool, _bootstrap),
    do: {:get, member_ref(pool, i), :static}

  defp address_instruction(<<0xB4, i::16, _::binary>>, pool, _bootstrap),
    do: {:get, member_ref(pool, i), :instance}

  defp address_instruction(<<0xBD, _::binary>>, _pool, _bootstrap), do: :new_array
  defp address_instruction(<<0x53, _::binary>>, _pool, _bootstrap), do: :array_store
  defp address_instruction(<<0x57, _::binary>>, _pool, _bootstrap), do: :pop

  defp address_instruction(<<0xBA, i::16, _::binary>>, pool, bootstrap) do
    {:ok, {:invokedynamic, bsm, nt}} = Map.fetch(pool, i)
    {:ok, {:name_and_type, _n, d}} = Map.fetch(pool, nt)
    descriptor = utf8(pool, d)

    case bootstrap |> Map.get(bsm, %{}) |> Map.get(:concat) do
      {recipe, constants} ->
        {:concat, recipe || concat_all(descriptor), constants, descriptor}

      nil ->
        {:indy, descriptor}
    end
  end

  defp address_instruction(here, pool, _bootstrap), do: copy_instruction(here, pool)

  # A class constant (`X.class`), else as `ldc/2`.
  defp address_ldc(pool, i) do
    with {:ok, {:class, n}} <- Map.fetch(pool, i),
         name when is_binary(name) <- Descriptor.class_name(utf8(pool, n)) do
      {:class, name}
    else
      _ -> ldc(pool, i)
    end
  end

  defp ldc(pool, i) do
    case Map.fetch(pool, i) do
      {:ok, {:string, s}} -> {:string, utf8(pool, s)}
      {:ok, {:int, v}} -> {:int, v}
      _ -> :push
    end
  end

  # The recipe of `makeConcat`: each argument in order.
  defp concat_all(descriptor) do
    case Descriptor.method(descriptor) do
      {:ok, {params, _}} -> String.duplicate("\u0001", length(params))
      :error -> ""
    end
  end

  ## Texts

  defp text_flow(false, _m, _pool, _bootstrap), do: nil

  defp text_flow(true, m, pool, bootstrap),
    do: text_flow({fn _class -> false end, fn _call, _at -> nil end}, m, pool, bootstrap)

  defp text_flow({enum?, gives}, m, pool, bootstrap) do
    static? = (m.access &&& 0x0008) != 0

    case Map.fetch(m.attrs, "Code") do
      {:ok, <<_::32, len::32, code::binary-size(len), _::binary>>} ->
        code
        |> flow_decode(0, pool, bootstrap, [])
        |> TextFlow.scan(m.descriptor, static?, enum?, &gives.(&1, {m.name <> m.descriptor, &2}))

      {:ok, _} ->
        fail(:invalid_bytecode)

      :error ->
        nil
    end
  end

  defp flow_decode(<<>>, _pc, _pool, _bootstrap, acc), do: Enum.reverse(acc)

  defp flow_decode(<<op, _::binary>> = here, pc, pool, bootstrap, acc) do
    len = instruction_length(op, here, pc)
    if len > byte_size(here), do: fail(:invalid_bytecode)
    acc = [{pc, flow_instruction(here, pc, pool, bootstrap)} | acc]
    flow_decode(skip(here, len), pc + len, pool, bootstrap, acc)
  end

  # As `Paths` reads it, but with the target of a lambda, class constants,
  # the class of an `instanceof`, and the arrays of references told apart.
  defp flow_instruction(<<0x32, _::binary>>, _pc, _pool, _bootstrap), do: :array_load
  defp flow_instruction(<<0x53, _::binary>>, _pc, _pool, _bootstrap), do: :array_store

  defp flow_instruction(<<0xC1, _::binary>> = here, pc, pool, _),
    do: instruction(here, pc, pool, nil)

  defp flow_instruction(<<0x12, i, _::binary>>, _pc, pool, _bootstrap), do: address_ldc(pool, i)

  defp flow_instruction(<<0x13, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: address_ldc(pool, i)

  defp flow_instruction(<<0xBA, i::16, _::binary>> = here, _pc, pool, bootstrap) do
    case {address_instruction(here, pool, bootstrap), lambda_targets(pool, i, bootstrap)} do
      {{:indy, descriptor}, [{target, kind} | _]} -> {:lambda, target, kind, descriptor}
      {instruction, _} -> instruction
    end
  end

  defp flow_instruction(here, pc, pool, bootstrap),
    do: path_instruction(here, pc, pool, bootstrap)

  ## Paths

  defp with_paths(parsed, _raw, _pool, _bootstrap, _class, nil), do: parsed

  defp with_paths(parsed, raw, pool, bootstrap, class, targets) do
    codes =
      for m <- raw, {:ok, code} <- [Map.fetch(m.attrs, "Code")], into: %{} do
        static? = (m.access &&& 0x0008) != 0
        {{m.name, m.descriptor}, path_code(code, pool, bootstrap, m.descriptor, static?)}
      end

    Enum.map(parsed, fn m ->
      key = {m.name, m.descriptor}

      if Map.has_key?(codes, key),
        do: %{m | paths: Paths.scan(codes, class, key, targets)},
        else: m
    end)
  end

  # The Code attribute as SdmapJavaArchive.Paths reads it.
  defp path_code(
         <<_stack::16, _locals::16, len::32, code::binary-size(len), n::16,
           table::binary-size(n * 8), acount::16, rest::binary>>,
         pool,
         bootstrap,
         descriptor,
         static?
       ) do
    {attrs, _} = attributes(rest, acount, pool, [])

    handlers =
      for <<start::16, stop::16, handler::16, type::16 <- table>>,
        do: {start, stop, handler, catch_type(pool, type)}

    code = path_decode(code, 0, pool, bootstrap, %{})

    %{
      code: code,
      types: Paths.types(code),
      handlers: handlers,
      lines: line_numbers(Map.get(attrs, "LineNumberTable")),
      descriptor: descriptor,
      static: static?
    }
  end

  defp path_code(_code, _pool, _bootstrap, _descriptor, _static?), do: fail(:invalid_bytecode)

  defp path_decode(<<>>, _pc, _pool, _bootstrap, acc), do: acc

  defp path_decode(<<op, _::binary>> = here, pc, pool, bootstrap, acc) do
    len = instruction_length(op, here, pc)
    if len > byte_size(here), do: fail(:invalid_bytecode)
    instr = path_instruction(here, pc, pool, bootstrap)
    path_decode(skip(here, len), pc + len, pool, bootstrap, Map.put(acc, pc, {instr, pc + len}))
  end

  defp path_instruction(<<0x01, _::binary>>, _pc, _pool, _bootstrap), do: :null

  defp path_instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x02..0x08,
    do: {:int, op - 0x03}

  defp path_instruction(<<0x10, v::8-signed, _::binary>>, _pc, _pool, _bootstrap), do: {:int, v}
  defp path_instruction(<<0x11, v::16-signed, _::binary>>, _pc, _pool, _bootstrap), do: {:int, v}
  defp path_instruction(<<0x12, i, _::binary>>, _pc, pool, _bootstrap), do: address_ldc(pool, i)

  defp path_instruction(<<0x13, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: address_ldc(pool, i)

  defp path_instruction(<<op, _::binary>>, _pc, _pool, _bootstrap)
       when op in 0x00..0x00 or op in 0x09..0x0F or op == 0x14,
       do: if(op == 0x00, do: {:stack, 0, 0}, else: :push)

  defp path_instruction(<<op, i, _::binary>>, _pc, _pool, _bootstrap) when op in 0x15..0x19,
    do: {:load, i}

  defp path_instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x1A..0x2D,
    do: {:load, rem(op - 0x1A, 4)}

  defp path_instruction(<<op, i, _::binary>>, _pc, _pool, _bootstrap) when op in 0x36..0x3A,
    do: {:store, i}

  defp path_instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x3B..0x4E,
    do: {:store, rem(op - 0x3B, 4)}

  defp path_instruction(<<0xC4, op, i::16, _::binary>>, _pc, _pool, _bootstrap)
       when op in 0x15..0x19,
       do: {:load, i}

  defp path_instruction(<<0xC4, op, i::16, _::binary>>, _pc, _pool, _bootstrap)
       when op in 0x36..0x3A,
       do: {:store, i}

  defp path_instruction(<<0xC4, 0x84, i::16, _::binary>>, _pc, _pool, _bootstrap), do: {:iinc, i}
  defp path_instruction(<<0x84, i, _::binary>>, _pc, _pool, _bootstrap), do: {:iinc, i}

  defp path_instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x2E..0x35,
    do: {:stack, 2, 1}

  defp path_instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x4F..0x56,
    do: {:stack, 3, 0}

  defp path_instruction(<<0x57, _::binary>>, _pc, _pool, _bootstrap), do: :pop
  defp path_instruction(<<0x59, _::binary>>, _pc, _pool, _bootstrap), do: :dup
  defp path_instruction(<<0x5A, _::binary>>, _pc, _pool, _bootstrap), do: :dup_x1
  defp path_instruction(<<0x5F, _::binary>>, _pc, _pool, _bootstrap), do: :swap

  # pop2, dup_x2, dup2 and its variants: their effect depends on the size
  # of the values.
  defp path_instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x58..0x5E,
    do: :forget

  defp path_instruction(<<0xBD, _::binary>>, _pc, _pool, _bootstrap), do: :new_array
  defp path_instruction(<<0xC1, _::binary>>, _pc, _pool, _bootstrap), do: :instanceof

  defp path_instruction(<<op, _::binary>>, _pc, _pool, _bootstrap)
       when op in 0x60..0x73 or op in 0x78..0x83 or op in 0x94..0x98,
       do: {:stack, 2, 1}

  defp path_instruction(<<op, _::binary>>, _pc, _pool, _bootstrap)
       when op in 0x74..0x77 or op in 0x85..0x93 or op in [0xBC, 0xBE],
       do: {:stack, 1, 1}

  defp path_instruction(<<op, off::16-signed, _::binary>>, pc, _pool, _bootstrap)
       when op in 0x99..0x9E,
       do: {:if, 1, Enum.at([:eq, :ne, nil, nil, nil, nil], op - 0x99), pc + off}

  defp path_instruction(<<op, off::16-signed, _::binary>>, pc, _pool, _bootstrap)
       when op in 0x9F..0xA6,
       do: {:if, 2, nil, pc + off}

  defp path_instruction(<<op, off::16-signed, _::binary>>, pc, _pool, _bootstrap)
       when op in 0xC6..0xC7,
       do: {:if, 1, nil, pc + off}

  defp path_instruction(<<0xA7, off::16-signed, _::binary>>, pc, _pool, _bootstrap),
    do: {:goto, pc + off}

  defp path_instruction(<<0xC8, off::32-signed, _::binary>>, pc, _pool, _bootstrap),
    do: {:goto, pc + off}

  defp path_instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in [0xA8, 0xA9, 0xC9],
    do: :stop

  defp path_instruction(<<0xC4, 0xA9, _::binary>>, _pc, _pool, _bootstrap), do: :stop

  defp path_instruction(<<op, _::binary>> = here, pc, pool, bootstrap) when op in [0xAA, 0xAB] do
    {:switch, default, cases} = instruction(here, pc, pool, bootstrap)
    {:switch, default, Enum.map(cases, &elem(&1, 1))}
  end

  defp path_instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0xAC..0xB0,
    do: {:return, :value}

  defp path_instruction(<<0xB1, _::binary>>, _pc, _pool, _bootstrap), do: {:return, :void}

  defp path_instruction(<<0xB2, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: {:get, member_ref(pool, i), :static}

  defp path_instruction(<<0xB3, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: {:put, member_ref(pool, i), :static}

  defp path_instruction(<<0xB4, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: {:get, member_ref(pool, i), :instance}

  defp path_instruction(<<0xB5, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: {:put, member_ref(pool, i), :instance}

  defp path_instruction(<<op, i::16, _::binary>>, _pc, pool, _bootstrap)
       when is_map_key(@invoke_kinds, op),
       do: {:invoke, member_ref(pool, i), @invoke_kinds[op]}

  defp path_instruction(<<0xBA, _::binary>> = here, _pc, pool, bootstrap),
    do: address_instruction(here, pool, bootstrap)

  defp path_instruction(<<0xBB, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: {:new, Descriptor.class_name(class_ref(pool, i))}

  defp path_instruction(<<0xBF, _::binary>>, _pc, _pool, _bootstrap), do: :throw

  defp path_instruction(<<0xC0, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: {:cast, Descriptor.class_name(class_ref(pool, i))}

  defp path_instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in [0xC2, 0xC3],
    do: {:stack, 1, 0}

  defp path_instruction(<<0xC5, _i::16, dims, _::binary>>, _pc, _pool, _bootstrap),
    do: {:stack, dims, 1}

  defp path_instruction(_here, _pc, _pool, _bootstrap), do: :forget

  ## Control flow

  # The Code attribute: its instructions decoded for SdmapJavaArchive.ControlFlow,
  # its exception table, and the line numbers and local variable names of
  # its own attributes.
  defp control_flow(
         <<_stack::16, _locals::16, len::32, code::binary-size(len), n::16,
           table::binary-size(n * 8), acount::16, rest::binary>>,
         pool,
         bootstrap,
         {class, descriptor, static?},
         places
       ) do
    {attrs, _} = attributes(rest, acount, pool, [])

    handlers =
      for <<start::16, stop::16, handler::16, type::16 <- table>>,
        do: {start, stop, handler, catch_type(pool, type)}

    lines = line_numbers(Map.get(attrs, "LineNumberTable"))
    locals = local_variables(Map.get(attrs, "LocalVariableTable"), pool)
    instructions = decode(code, 0, pool, bootstrap, [])

    flow = %{
      code: path_decode(code, 0, pool, bootstrap, %{}),
      descriptor: descriptor,
      static: static?,
      class: class,
      places: places
    }

    ControlFlow.build(instructions, len, handlers, lines, locals, not static?, flow)
  end

  defp control_flow(_code, _pool, _bootstrap, _method, _places), do: fail(:invalid_bytecode)

  defp catch_type(_pool, 0), do: nil
  defp catch_type(pool, i), do: Descriptor.class_name(class_ref(pool, i))

  defp line_numbers(nil), do: []

  defp line_numbers(<<count::16, entries::binary-size(count * 4)>>),
    do: for(<<pc::16, line::16 <- entries>>, do: {pc, line})

  defp line_numbers(_), do: fail(:invalid_bytecode)

  defp local_variables(nil, _pool), do: []

  defp local_variables(<<count::16, entries::binary-size(count * 10)>>, pool) do
    for <<start::16, length::16, name::16, type::16, slot::16 <- entries>>,
      do: {start, length, utf8(pool, name), utf8(pool, type), slot}
  end

  defp local_variables(_, _pool), do: fail(:invalid_bytecode)

  defp decode(<<>>, _pc, _pool, _bootstrap, acc), do: Enum.reverse(acc)

  defp decode(<<op, _::binary>> = here, pc, pool, bootstrap, acc) do
    len = instruction_length(op, here, pc)
    if len > byte_size(here), do: fail(:invalid_bytecode)
    instr = instruction(here, pc, pool, bootstrap)
    decode(skip(here, len), pc + len, pool, bootstrap, [{pc, instr} | acc])
  end

  @relations [:eq, :ne, :lt, :ge, :gt, :le]
  # From i2l to i2s, in the order of the opcodes.
  @conversions {:J, :F, :D, "I", :F, :D, "I", "J", :D, "I", "J", "F", "B", "C", "S"}

  defp instruction(<<op, i::16, _::binary>>, _pc, pool, _bootstrap) when op in 0xB6..0xB9,
    do: {:call, member_ref(pool, i), if(op == 0xB8, do: :static, else: :instance)}

  defp instruction(<<0xBA, i::16, _::binary>>, _pc, pool, bootstrap) do
    with {:invokedynamic, bsm, _} <- pool[i],
         %{cases: [_ | _] = cases} <- bootstrap[bsm] do
      {:type_switch, cases}
    else
      _ ->
        {:lambda, Enum.map(lambda_targets(pool, i, bootstrap), &elem(&1, 0)), captured(pool, i)}
    end
  end

  # The operations on numbers, in the order of the opcodes, four types each.
  defp instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x60..0x73,
    do: {:binary, Enum.at(["+", "-", "*", "/", "%"], div(op - 0x60, 4))}

  defp instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x7E..0x83,
    do: {:binary, Enum.at(["&", "|", "^"], div(op - 0x7E, 2))}

  defp instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x78..0x7D,
    do: {:binary, Enum.at(["<<", ">>", ">>>"], div(op - 0x78, 2))}

  defp instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x74..0x77, do: :negate

  # A conversion between numbers, with an atom where Java does it by itself.
  defp instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x85..0x93,
    do: {:convert, elem(@conversions, op - 0x85)}

  defp instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x2E..0x35,
    do: :array_load

  defp instruction(<<0xC0, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: {:cast, Descriptor.class_name(class_ref(pool, i))}

  defp instruction(<<0xBB, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: {:new, Descriptor.class_name(class_ref(pool, i))}

  defp instruction(<<0xB4, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: {:get, member_ref(pool, i)}

  defp instruction(<<0xB5, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: {:put, member_ref(pool, i)}

  defp instruction(<<0xB2, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: {:get_static, member_ref(pool, i)}

  defp instruction(<<0xB3, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: {:put_static, member_ref(pool, i)}

  defp instruction(<<0xBF, _::binary>>, _pc, _pool, _bootstrap), do: :throw
  defp instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0xAC..0xB1, do: :return

  defp instruction(<<op, off::16-signed, _::binary>>, pc, _pool, _bootstrap)
       when op in 0x99..0x9E,
       do: {:if, :zero, Enum.at(@relations, op - 0x99), pc + off}

  defp instruction(<<op, off::16-signed, _::binary>>, pc, _pool, _bootstrap)
       when op in 0x9F..0xA4,
       do: {:if, :compare, Enum.at(@relations, op - 0x9F), pc + off}

  defp instruction(<<op, off::16-signed, _::binary>>, pc, _pool, _bootstrap)
       when op in 0xA5..0xA6,
       do: {:if, :same, Enum.at(@relations, op - 0xA5), pc + off}

  defp instruction(<<op, off::16-signed, _::binary>>, pc, _pool, _bootstrap)
       when op in 0xC6..0xC7,
       do: {:if, :null, Enum.at(@relations, op - 0xC6), pc + off}

  # jsr and ret (class files before version 50) are followed like goto and
  # an end.
  defp instruction(<<op, off::16-signed, _::binary>>, pc, _pool, _bootstrap)
       when op in [0xA7, 0xA8],
       do: {:goto, pc + off}

  defp instruction(<<op, off::32-signed, _::binary>>, pc, _pool, _bootstrap)
       when op in [0xC8, 0xC9],
       do: {:goto, pc + off}

  defp instruction(<<0xA9, _::binary>>, _pc, _pool, _bootstrap), do: :ret
  defp instruction(<<0xC4, 0xA9, _::binary>>, _pc, _pool, _bootstrap), do: :ret

  defp instruction(<<0xAA, _::binary>> = here, pc, _pool, _bootstrap) do
    pad = rem(4 - rem(pc + 1, 4), 4)
    <<default::32-signed, low::32-signed, high::32-signed, rest::binary>> = skip(here, 1 + pad)
    offsets = for <<off::32-signed <- binary_part(rest, 0, (high - low + 1) * 4)>>, do: off
    cases = offsets |> Enum.with_index(low) |> Enum.map(fn {off, v} -> {v, pc + off} end)
    {:switch, pc + default, cases}
  end

  defp instruction(<<0xAB, _::binary>> = here, pc, _pool, _bootstrap) do
    pad = rem(4 - rem(pc + 1, 4), 4)
    <<default::32-signed, pairs::32-signed, rest::binary>> = skip(here, 1 + pad)

    cases =
      for <<v::32-signed, off::32-signed <- binary_part(rest, 0, pairs * 8)>>, do: {v, pc + off}

    {:switch, pc + default, cases}
  end

  defp instruction(<<0x01, _::binary>>, _pc, _pool, _bootstrap), do: {:const, "null", "null"}

  defp instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x02..0x08,
    do: {:const, Integer.to_string(op - 0x03), "I"}

  defp instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x09..0x0A,
    do: {:const, Integer.to_string(op - 0x09), "J"}

  defp instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x0B..0x0D,
    do: {:const, "#{op - 0x0B}.0", "F"}

  defp instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x0E..0x0F,
    do: {:const, "#{op - 0x0E}.0", "D"}

  defp instruction(<<0x10, v::8-signed, _::binary>>, _pc, _pool, _bootstrap),
    do: {:const, Integer.to_string(v), "I"}

  defp instruction(<<0x11, v::16-signed, _::binary>>, _pc, _pool, _bootstrap),
    do: {:const, Integer.to_string(v), "I"}

  defp instruction(<<0x12, i, _::binary>>, _pc, pool, _bootstrap), do: number_constant(pool, i)

  defp instruction(<<op, i::16, _::binary>>, _pc, pool, _bootstrap) when op in [0x13, 0x14],
    do: number_constant(pool, i)

  defp instruction(<<op, slot, _::binary>>, _pc, _pool, _bootstrap) when op in 0x15..0x19,
    do: {:load, slot}

  defp instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x1A..0x2D,
    do: {:load, rem(op - 0x1A, 4)}

  defp instruction(<<0xC4, op, slot::16, _::binary>>, _pc, _pool, _bootstrap)
       when op in 0x15..0x19,
       do: {:load, slot}

  # Stores to local variables (istore to astore): a store to slot 0 may
  # replace `this`; the counter and length of a loop over an array; and
  # the variables a path that has no other step changes.
  defp instruction(<<op, slot, _::binary>>, _pc, _pool, _bootstrap) when op in 0x36..0x3A,
    do: {:store, slot}

  defp instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x3B..0x4E,
    do: {:store, rem(op - 0x3B, 4)}

  defp instruction(<<0xC4, op, slot::16, _::binary>>, _pc, _pool, _bootstrap)
       when op in 0x36..0x3A,
       do: {:store, slot}

  defp instruction(<<0x84, slot, by::8-signed, _::binary>>, _pc, _pool, _bootstrap),
    do: {:iinc, slot, by}

  defp instruction(<<0xC4, 0x84, slot::16, by::16-signed, _::binary>>, _pc, _pool, _bootstrap),
    do: {:iinc, slot, by}

  defp instruction(<<0xBE, _::binary>>, _pc, _pool, _bootstrap), do: :array_length

  defp instruction(<<0x94, _::binary>>, _pc, _pool, _bootstrap), do: :compare

  # Of numbers that may be NaN, which then count as less or greater.
  defp instruction(<<op, _::binary>>, _pc, _pool, _bootstrap) when op in 0x95..0x98,
    do: {:compare, if(op in [0x95, 0x97], do: :lt, else: :gt)}

  defp instruction(<<0xC1, i::16, _::binary>>, _pc, pool, _bootstrap),
    do: {:instanceof, Descriptor.class_name(class_ref(pool, i))}

  defp instruction(_here, _pc, _pool, _bootstrap), do: :other

  # Number and string constants with their value, a string as Java writes
  # it (`"text"`), cut after 200 characters.
  defp number_constant(pool, i) do
    case Map.get(pool, i) do
      {:int, v} -> {:const, Integer.to_string(v), "I"}
      {:long, v} -> {:const, Integer.to_string(v), "J"}
      {:float, <<f::float-32>>} -> {:const, float_string(short_float(f)), "F"}
      {:double, <<f::float-64>>} -> {:const, float_string(f), "D"}
      {:string, n} -> {:const, string_entry(Map.get(pool, n)), "Ljava/lang/String;"}
      {:class, n} -> class_literal(utf8(pool, n))
      _ -> :other
    end
  end

  defp string_entry({:utf8, text}) when is_binary(text), do: string_literal(text)
  defp string_entry(_entry), do: "\"…\""

  @max_string 200

  @doc false
  # A string as Java writes it (`"text"`), cut after #{@max_string}
  # characters; `"…"` for one that is no valid UTF-8 or holds characters
  # that are not printable.
  @spec string_literal(String.t()) :: String.t()
  def string_literal(text) do
    codepoints = if String.valid?(text), do: String.codepoints(text), else: [nil]

    if Enum.all?(codepoints, &printable?/1) do
      {shown, cut} =
        if length(codepoints) > @max_string,
          do: {Enum.take(codepoints, @max_string - 1), "…"},
          else: {codepoints, ""}

      "\"" <> Enum.map_join(shown, &escape_char/1) <> cut <> "\""
    else
      "\"…\""
    end
  end

  defp printable?(c) when c in ["\n", "\t", "\r"], do: true
  defp printable?(<<cp::utf8>> = c), do: cp >= 0x20 and cp != 0x7F and String.printable?(c)
  defp printable?(_c), do: false

  defp escape_char("\\"), do: "\\\\"
  defp escape_char("\""), do: "\\\""
  defp escape_char("\n"), do: "\\n"
  defp escape_char("\t"), do: "\\t"
  defp escape_char("\r"), do: "\\r"
  defp escape_char(char), do: char

  # How many values an invokedynamic takes from the stack: the parameters
  # of its call site (the values a lambda captures), or nil if unknown.
  defp captured(pool, i) do
    with {:ok, {:invokedynamic, _bsm, nt}} <- Map.fetch(pool, i),
         {:ok, {:name_and_type, _n, d}} <- Map.fetch(pool, nt),
         {:ok, {params, _}} <- Descriptor.method(utf8(pool, d)) do
      length(params)
    else
      _ -> nil
    end
  end

  # A class literal (`TimeoutException.class`) by the class's simple name,
  # as the source writes it (`Owner.Status.class`).
  defp class_literal(internal) do
    case Descriptor.class_name(internal) do
      nil ->
        :other

      name ->
        {:const, Descriptor.simple_name(name) <> ".class", "Ljava/lang/Class;"}
    end
  end

  defp string(pool, i, {calls, strings, seq}) do
    case string_constant(pool, i, []) do
      [s] -> {calls, [s | strings], [{:string, s} | seq]}
      [] -> {calls, strings, class_constant(pool, i, seq)}
    end
  end

  # The method that a lambda or method reference implements, if the
  # invokedynamic creates one with LambdaMetafactory: [{target, {interface,
  # name, descriptor}}], the interface being the return type of the call
  # site's descriptor; [] otherwise.
  defp lambda_implementation(pool, i, bootstrap) do
    with {:ok, {:invokedynamic, bsm, nt}} <- Map.fetch(pool, i),
         %{sam: sam} when is_binary(sam) <- bootstrap[bsm],
         [{target, _kind} | _] <- lambda_targets(pool, i, bootstrap),
         {:ok, {:name_and_type, n, d}} <- Map.fetch(pool, nt),
         {:ok, {_params, interface}} <- Descriptor.method(utf8(pool, d)) do
      [{target, {interface, utf8(pool, n), sam}}]
    else
      _ -> []
    end
  end

  defp lambda_targets(pool, i, bootstrap) do
    case Map.fetch(pool, i) do
      {:ok, {:invokedynamic, bsm, nt}} ->
        targets = bootstrap |> Map.get(bsm, %{targets: []}) |> Map.get(:targets)
        Enum.map(targets, &on_receiver(&1, pool, nt))

      _ ->
        fail(:invalid_constant_reference)
    end
  end

  # A method reference on an object (`repository::save`) names the class of
  # the object, the first captured value, as a call on it does. Compilers
  # before Java 23 name the class that declares the method instead.
  defp on_receiver({{_class, name, descriptor}, kind} = target, pool, nt)
       when kind in [:virtual, :interface] do
    with {:ok, {:name_and_type, _n, d}} <- Map.fetch(pool, nt),
         ["L" <> _ = receiver | _] <- parameter_descriptors(utf8(pool, d)) do
      {{reference_type(receiver), name, descriptor}, kind}
    else
      _ -> target
    end
  end

  defp on_receiver(target, _pool, _nt), do: target

  # The class constants of the sequence, in code order, once each.
  defp class_constants(sequence), do: for({:class, name} <- sequence, uniq: true, do: name)

  # A class constant (`X.class`) loaded by ldc, for the method's `classes`.
  defp class_constant(pool, i, seq) do
    case Map.fetch(pool, i) do
      {:ok, {:class, n}} ->
        case Descriptor.class_name(utf8(pool, n)) do
          nil -> seq
          name -> [{:class, name} | seq]
        end

      _ ->
        seq
    end
  end

  defp string_constant(pool, i, strings) do
    case Map.fetch(pool, i) do
      {:ok, {:string, s}} -> [utf8(pool, s) | strings]
      _ -> strings
    end
  end

  # Lengths of JVM instructions, in bytes, including the opcode.
  defp instruction_length(op, _here, _pc) when op in 0x00..0x0F, do: 1
  defp instruction_length(0x10, _, _), do: 2
  defp instruction_length(0x11, _, _), do: 3
  defp instruction_length(0x12, _, _), do: 2
  defp instruction_length(op, _, _) when op in [0x13, 0x14], do: 3
  defp instruction_length(op, _, _) when op in 0x15..0x19, do: 2
  defp instruction_length(op, _, _) when op in 0x1A..0x35, do: 1
  defp instruction_length(op, _, _) when op in 0x36..0x3A, do: 2
  defp instruction_length(op, _, _) when op in 0x3B..0x83, do: 1
  defp instruction_length(0x84, _, _), do: 3
  defp instruction_length(op, _, _) when op in 0x85..0x98, do: 1
  defp instruction_length(op, _, _) when op in 0x99..0xA8, do: 3
  defp instruction_length(0xA9, _, _), do: 2

  defp instruction_length(0xAA, here, pc) do
    pad = rem(4 - rem(pc + 1, 4), 4)
    <<_default::32, low::32-signed, high::32-signed, _::binary>> = skip(here, 1 + pad)
    if high < low, do: fail(:invalid_bytecode)
    1 + pad + 12 + (high - low + 1) * 4
  end

  defp instruction_length(0xAB, here, pc) do
    pad = rem(4 - rem(pc + 1, 4), 4)
    <<_default::32, pairs::32-signed, _::binary>> = skip(here, 1 + pad)
    if pairs < 0, do: fail(:invalid_bytecode)
    1 + pad + 8 + pairs * 8
  end

  defp instruction_length(op, _, _) when op in 0xAC..0xB1, do: 1
  defp instruction_length(op, _, _) when op in 0xB2..0xB8, do: 3
  defp instruction_length(op, _, _) when op in [0xB9, 0xBA], do: 5
  defp instruction_length(0xBB, _, _), do: 3
  defp instruction_length(0xBC, _, _), do: 2
  defp instruction_length(0xBD, _, _), do: 3
  defp instruction_length(op, _, _) when op in [0xBE, 0xBF], do: 1
  defp instruction_length(op, _, _) when op in [0xC0, 0xC1], do: 3
  defp instruction_length(op, _, _) when op in [0xC2, 0xC3], do: 1
  defp instruction_length(0xC4, <<_, 0x84, _::binary>>, _), do: 6
  defp instruction_length(0xC4, _, _), do: 4
  defp instruction_length(0xC5, _, _), do: 4
  defp instruction_length(op, _, _) when op in [0xC6, 0xC7], do: 3
  defp instruction_length(op, _, _) when op in [0xC8, 0xC9], do: 5
  defp instruction_length(_op, _, _), do: fail(:invalid_bytecode)

  defp skip(bin, n) when n <= byte_size(bin), do: binary_part(bin, n, byte_size(bin) - n)
  defp skip(_bin, _n), do: fail(:invalid_bytecode)

  defp fail(reason), do: throw({:class_file, reason})
end
