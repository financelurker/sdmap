# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapGrpcJava.Code do
  @moduledoc """
  How an artifact's own code uses the generated gRPC classes
  (`SdmapGrpcJava.Generated`), read from parsed class files.

    * **Implementations**: methods of classes that extend a service base
      (`…ImplBase`, `AsyncService`, directly or through other classes)
      and override one of its methods.
    * **Calls**: calls of stub methods.
    * **Registrations** (plain grpc-java): a class whose constructor is
      called in a method that later calls `addService` on a server builder
      (`ServerBuilder`, `NettyServerBuilder`, `InProcessServerBuilder` …).
    * **Stub factories** (plain grpc-java): calls of the generated
      `newStub`, `newBlockingStub`, `newBlockingV2Stub` and
      `newFutureStub`, which build a stub on a channel of the code's own.
    * **Channel targets** (plain grpc-java): the string constant passed to
      `forTarget(…)` or `forAddress(…)` of `ManagedChannelBuilder`, of the
      Netty and OkHttp channel builders, or to `Grpc.newChannelBuilder(…)`
      and `Grpc.newChannelBuilderForAddress(…)`; not a constant passed to
      a call that computes the target, such as `System.getenv("TARGET")`.

  For the setup (`servers/1`, `channels/1`, `stubs/2`), the methods that
  build a server, a channel or a stub, by the same calls.

  Registrations, stub factories and targets are found by pairing calls
  with what comes before them in the bytecode; they are heuristic.
  """

  alias SdmapGrpcJava.Generated
  alias SdmapJavaArchive.ClassFile

  @stub_factories ~w(newStub newBlockingStub newBlockingV2Stub newFutureStub)
  @channel_builders [
    "io.grpc.ManagedChannelBuilder",
    "io.grpc.ForwardingChannelBuilder",
    "io.grpc.ForwardingChannelBuilder2",
    "io.grpc.netty.NettyChannelBuilder",
    "io.grpc.netty.shaded.io.grpc.netty.NettyChannelBuilder",
    "io.grpc.okhttp.OkHttpChannelBuilder"
  ]
  @channel_targets for(b <- @channel_builders, m <- ["forTarget", "forAddress"], do: {b, m}) ++
                     [
                       {"io.grpc.Grpc", "newChannelBuilder"},
                       {"io.grpc.Grpc", "newChannelBuilderForAddress"}
                     ]

  @typedoc "A method of a parsed class, with the class's name."
  @type located :: {String.t(), ClassFile.method()}

  @doc """
  The implementations among `classes`: each overriding method with the
  gRPC method it implements. `types` gives the super class and interfaces
  of every class that is known, own or generated, by name.
  """
  @spec implementations(
          [ClassFile.t()],
          %{String.t() => {String.t() | nil, [String.t()]}},
          Generated.t()
        ) :: [{located(), Generated.rpc()}]
  def implementations(classes, types, table) do
    by_class =
      Enum.group_by(
        for(
          {{class, name, descriptor}, {:service, rpc}} <- table.methods,
          do: {class, {name, descriptor}, rpc}
        ),
        &elem(&1, 0),
        &{elem(&1, 1), elem(&1, 2)}
      )

    for c <- classes,
        bases = c.name |> ancestors(types) |> Enum.filter(&Map.has_key?(by_class, &1)),
        bases != [],
        served = Map.new(Enum.flat_map(bases, &by_class[&1])),
        m <- c.methods,
        "static" not in m.access and "abstract" not in m.access,
        rpc = served[{m.name, m.descriptor}],
        rpc != nil,
        do: {{c.name, m}, rpc}
  end

  @doc """
  The calls of stub methods in `classes`, once per calling method and
  called stub method, with the gRPC method and the generated outer class
  of the stub.
  """
  @spec calls([ClassFile.t()], Generated.t()) ::
          [{located(), Generated.rpc(), String.t(), Generated.method_ref()}]
  def calls(classes, table) do
    for c <- classes,
        m <- c.methods,
        {owner, _, _} = call <- m.calls,
        {:stub, rpc} <- [Map.get(table.methods, call)],
        uniq: true,
        do: {{c.name, m}, rpc, Generated.outer(owner), call}
  end

  @doc """
  The classes that `classes` register with a server builder: those whose
  constructor is called before a call of `addService` on a class whose
  name ends with `ServerBuilder`, in the same method.
  """
  @spec registered([ClassFile.t()]) :: MapSet.t(String.t())
  def registered(classes) do
    for c <- classes,
        m <- c.methods,
        class <- registered_in(m.sequence, [], []),
        into: MapSet.new(),
        do: class
  end

  defp registered_in([], _pending, found), do: found

  defp registered_in([{:call, {class, "<init>", _}} | rest], pending, found),
    do: registered_in(rest, [class | pending], found)

  defp registered_in([{:call, {owner, "addService", _}} | rest], pending, found) do
    if String.ends_with?(owner, "ServerBuilder"),
      do: registered_in(rest, pending, pending ++ found),
      else: registered_in(rest, pending, found)
  end

  defp registered_in([_ | rest], pending, found), do: registered_in(rest, pending, found)

  @doc """
  The generated outer classes whose stubs `classes` build with a stub
  factory, each with the classes that do so, sorted.
  """
  @spec stub_factories([ClassFile.t()], Generated.t()) :: %{String.t() => [String.t()]}
  def stub_factories(classes, table) do
    for(
      c <- classes,
      m <- c.methods,
      {outer, name, _} <- m.calls,
      name in @stub_factories,
      Map.has_key?(table.services, outer),
      uniq: true,
      do: {outer, c.name}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {outer, users} -> {outer, Enum.sort(users)} end)
  end

  @doc """
  The channel targets of each of `classes`, sorted, for the classes that
  have any: those it passes to a channel builder as a string constant,
  and those of the channel factories of `classes` that it calls. A channel
  factory is a method that returns a channel (`io.grpc.ManagedChannel` or
  `io.grpc.Channel`) and passes a constant target to a channel builder,
  as in `static ManagedChannel shop() { return
  ManagedChannelBuilder.forTarget("dns:///shop:9090").build(); }`.
  """
  @spec targets([ClassFile.t()]) :: %{String.t() => [String.t()]}
  def targets(classes) do
    factories =
      for c <- classes,
          m <- c.methods,
          String.ends_with?(m.descriptor, [")Lio/grpc/ManagedChannel;", ")Lio/grpc/Channel;"]),
          found = method_targets(m),
          found != [],
          into: %{},
          do: {{c.name, m.name, m.descriptor}, found}

    for c <- classes,
        found =
          Enum.flat_map(c.methods, &method_targets/1) ++
            for(m <- c.methods, call <- m.calls, t <- Map.get(factories, call, []), do: t),
        found != [],
        into: %{},
        do: {c.name, found |> Enum.uniq() |> Enum.sort()}
  end

  # The string constants that a method passes to a channel builder as
  # its target: the constants right before the call, not those before a
  # call in between, which may compute the target from them.
  defp method_targets(m) do
    for %{heuristic: false, strings: [target | _]} <- ClassFile.call_sites(m, @channel_targets),
        uniq: true,
        do: target
  end

  ## Setup

  @doc """
  The methods among `classes` that build a server: those that call
  `addService` on a class whose name ends with `ServerBuilder`.
  """
  @spec servers([ClassFile.t()]) :: [located()]
  def servers(classes) do
    for c <- classes,
        m <- c.methods,
        Enum.any?(m.calls, fn {owner, name, _} ->
          name == "addService" and String.ends_with?(owner, "ServerBuilder")
        end),
        do: {c.name, m}
  end

  @doc """
  The channels that methods among `classes` build: each method with the
  string constant it passes as target to a channel builder (see
  `targets/1`), once per method and target.
  """
  @spec channels([ClassFile.t()]) :: [{located(), String.t()}]
  def channels(classes) do
    for c <- classes,
        m <- c.methods,
        target <- method_targets(m),
        do: {{c.name, m}, target}
  end

  @doc """
  The stubs that methods among `classes` build with a stub factory of a
  generated class: each method with the stub class (the factory's return
  type), once per method and stub class.
  """
  @spec stubs([ClassFile.t()], Generated.t()) :: [{located(), String.t()}]
  def stubs(classes, table) do
    for c <- classes,
        m <- c.methods,
        {outer, name, descriptor} <- m.calls,
        name in @stub_factories,
        Map.has_key?(table.services, outer),
        stub = return_class(descriptor),
        stub != nil,
        uniq: true,
        do: {{c.name, m}, stub}
  end

  defp return_class(descriptor) do
    case String.split(descriptor, ")", parts: 2) do
      [_, "L" <> rest] -> rest |> String.trim_trailing(";") |> String.replace("/", ".")
      _ -> nil
    end
  end

  @doc """
  The interceptors that methods among `classes` apply, from the
  constructors called before the call that applies them in the same
  method (heuristic, like `registered/1`):

    * `ServerInterceptors.intercept(service, interceptors…)`: server
      interceptors of the service classes constructed there (`{:services,
      classes}`), with `order` (the last one runs first, so it gets 0)
    * `intercept(…)` on a server builder: server interceptors of every
      service of the server (`:server`)
    * `ClientInterceptors.intercept(channel, interceptors…)` and
      `intercept(…)` on a channel builder: client interceptors of the
      channels that the method builds (`:channels`), with `order` for the
      former

  An interceptor is a class whose ancestors (`types`, see `ancestors/2`)
  include `io.grpc.ServerInterceptor` or `io.grpc.ClientInterceptor`.
  """
  @spec interceptions([ClassFile.t()], %{String.t() => {String.t() | nil, [String.t()]}}) :: [
          %{
            method: located(),
            interceptor: String.t(),
            side: String.t(),
            scope: :server | :channels | {:services, [String.t()]},
            order: non_neg_integer() | nil
          }
        ]
  def interceptions(classes, types) do
    side = fn class ->
      ancestors = ancestors(class, types)

      cond do
        "io.grpc.ServerInterceptor" in ancestors -> "server"
        "io.grpc.ClientInterceptor" in ancestors -> "client"
        true -> nil
      end
    end

    for c <- classes,
        m <- c.methods,
        found <- intercepted(m.sequence, [], [], side),
        uniq: true,
        do: Map.put(found, :method, {c.name, m})
  end

  defp intercepted([], _pending, found, _side), do: Enum.reverse(found)

  defp intercepted([{:call, {class, "<init>", _}} | rest], pending, found, side),
    do: intercepted(rest, pending ++ [class], found, side)

  defp intercepted([{:call, {owner, "intercept", _}} | rest], pending, found, side) do
    interceptors = Enum.filter(pending, &(side.(&1) != nil))
    others = Enum.reject(pending, &(side.(&1) != nil))
    n = length(interceptors)

    ordered =
      for {class, i} <- Enum.with_index(interceptors),
          do: %{interceptor: class, side: side.(class), order: n - 1 - i}

    new =
      case scope(owner, others) do
        nil ->
          []

        {wanted, scope, keep_order} ->
          for f <- ordered, f.side == wanted, do: scoped(f, scope, keep_order)
      end

    intercepted(rest, if(new == [], do: pending, else: others), Enum.reverse(new) ++ found, side)
  end

  defp intercepted([_ | rest], pending, found, side), do: intercepted(rest, pending, found, side)

  defp scoped(found, scope, true), do: Map.put(found, :scope, scope)
  defp scoped(found, scope, false), do: Map.put(%{found | order: nil}, :scope, scope)

  # What an `intercept` call of `owner` applies to: the side of the
  # interceptors it takes, their scope, and whether their place is fixed.
  defp scope("io.grpc.ServerInterceptors", others), do: {"server", {:services, others}, true}
  defp scope("io.grpc.ClientInterceptors", _others), do: {"client", :channels, true}

  defp scope(owner, _others) do
    cond do
      String.ends_with?(owner, "ServerBuilder") ->
        {"server", :server, false}

      owner in @channel_builders or String.ends_with?(owner, "ChannelBuilder") ->
        {"client", :channels, false}

      true ->
        nil
    end
  end

  @doc """
  The ancestors of a class (its super classes and interfaces, at any
  depth, not the class itself), as far as `types` knows them, sorted.
  """
  @spec ancestors(String.t(), %{String.t() => {String.t() | nil, [String.t()]}}) :: [String.t()]
  def ancestors(class, types) do
    [class] |> walk(types, MapSet.new([class])) |> MapSet.delete(class) |> Enum.sort()
  end

  defp walk([], _types, seen), do: seen

  defp walk([class | rest], types, seen) do
    {super, interfaces} = Map.get(types, class, {nil, []})
    next = Enum.reject(List.wrap(super) ++ interfaces, &MapSet.member?(seen, &1))
    walk(rest ++ next, types, Enum.into(next, seen))
  end
end
