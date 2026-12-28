# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.GrpcBeans do
  @moduledoc """
  gRPC channels and stubs that an application's own `@Bean` methods build
  with grpc-java, and the stub calls of the beans that Spring injects them
  into. It builds on the `grpc.requests` that the `grpc_java` analyzer
  recorded on calling methods.

    * A **channel bean** is a `@Bean` method that returns an
      `io.grpc.ManagedChannel` or `io.grpc.Channel`; its target is the
      first argument of the channel builder it calls (`forTarget`,
      `forAddress`, `Grpc.newChannelBuilder` …), if the code shows it: a
      string constant, a field or property that `SdmapSpring.CodeValues`
      knows (such as a `@Value` field), or a parameter of the method
      annotated `@Value`. Its target may hold placeholders; one it cannot
      read (an environment variable read by the code, a computed text) is
      `nil`.
    * A **stub bean** is a `@Bean` method that returns the stub that it
      builds with a stub factory (`newBlockingStub(channel)` …), on a
      channel bean that is a parameter of the method or that it gets by
      calling a channel bean method of its class.
    * A **use** is a call of a stub (`grpc.requests`) in a class that
      either builds stubs of that service on a channel bean injected into
      it (a constructor parameter or an `@Autowired` field of a channel
      type), or gets a stub bean of that stub class injected. Which bean
      Spring injects is read as for HTTP clients
      (`SdmapSpring.Registrations.injected/3`): by `@Qualifier`, else by
      name, else the only bean of the type; with several and no hint, the
      call gets no use. Uses are heuristic, since the injection is
      inferred from the code.

  Everything is read, never run; the results are sorted.
  """

  alias SdmapJavaArchive.ClassFile
  alias SdmapSpring.{Beans, CodeValues, Injection, Java, Registrations}

  @channel_types ["io.grpc.ManagedChannel", "io.grpc.Channel"]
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
  @stub_factories ~w(newStub newBlockingStub newBlockingV2Stub newFutureStub)
  @value "org.springframework.beans.factory.annotation.Value"

  @typedoc "A channel bean: bean name, type, `@Bean` method and target text."
  @type channel :: %{
          bean: String.t(),
          type: String.t(),
          method: SdmapSdk.Element.t(),
          target: String.t() | nil
        }

  @typedoc """
  A call of a stub through a channel bean: the calling method, the gRPC
  method, the channel bean and the source lines of the stub calls.
  """
  @type use :: %{
          method: SdmapSdk.Element.t(),
          rpc: %{String.t() => String.t()},
          channel: channel(),
          lines: [pos_integer()]
        }

  @doc """
  The channel beans among `classes`, sorted by bean name, and the uses of
  them.
  """
  @spec beans(Java.t(), [SdmapSdk.Element.t()], CodeValues.context()) :: {[channel()], [use()]}
  def beans(java, classes, context) do
    beans =
      for c <- classes, m <- Java.methods(java, c), Beans.bean_method?(java, m), do: {c, m}

    if Enum.any?(beans, fn {_, m} -> channel?(m) end),
      do: beans(java, classes, context, beans),
      else: {[], []}
  end

  defp beans(java, classes, context, beans) do
    # Only the code of these classes counts.
    calling = Enum.filter(classes, fn c -> java |> Java.methods(c) |> Enum.any?(&calls?/1) end)
    read = Enum.uniq(calling ++ for({c, _} <- beans, do: c))
    parsed = for c <- read, {:ok, p} <- [parse(context.read, c)], into: %{}, do: {c.key, p}

    channels =
      for {class, m} <- beans,
          channel?(m),
          do: %{
            bean: Registrations.bean_name(m),
            type: m.attributes["returns"],
            method: m,
            target: target(context, m, code(parsed[class.key], m))
          }

    channels = Enum.sort_by(channels, &{&1.bean, &1.method.key})
    stubs = stubs(beans, parsed, channels)

    uses =
      for class <- classes,
          points = Injection.points(java, class),
          points != [],
          m <- Java.methods(java, class),
          request <- get_in(m.attributes, ["grpc", "requests"]) || [],
          is_binary(request["stub"]),
          bean <- channels_of(parsed[class.key], points, request["stub"], channels, stubs),
          channel = Enum.find(channels, &(&1.bean == bean)),
          uniq: true,
          do: %{
            method: m,
            rpc: Map.take(request, ["address", "streaming", "request", "response"]),
            channel: channel,
            found: Map.take(request, ["lines", "nodes"])
          }

    {channels, Enum.sort_by(uses, &{&1.method.key, &1.rpc["address"], &1.channel.bean})}
  end

  defp channel?(method), do: method.attributes["returns"] in @channel_types
  defp calls?(method), do: get_in(method.attributes, ["grpc", "requests"]) not in [nil, []]

  defp parse(read, class) do
    with {:ok, bytes} <- read.(class), do: ClassFile.parse(bytes, addresses: @channel_targets)
  end

  defp code(nil, _method), do: nil

  defp code(parsed, method) do
    signature = Java.signature(method)
    Enum.find(parsed.methods, &("#{&1.name}#{&1.descriptor}" == signature))
  end

  # The text of the first argument of the method's first channel builder call.
  defp target(_context, _method, nil), do: nil

  defp target(context, method, code) do
    case code.addresses do
      [%{arguments: [value | _]} | _] when is_list(value) ->
        text(context, method, value) || followed(context, method, code)

      _ ->
        nil
    end
  end

  # The only text that other code gives, such as the method that
  # returns the target.
  defp followed(context, method, code) do
    [%{arguments: [value | _]} | _] = CodeValues.followed(context, method, code).addresses

    case context |> CodeValues.trace(method, value) |> Enum.map(&text(context, method, &1)) do
      [only] -> only
      _ -> nil
    end
  end

  defp text(context, method, value) do
    Enum.reduce_while(value, "", fn part, acc ->
      case part_text(context, method, part) do
        nil -> {:halt, nil}
        text -> {:cont, acc <> text}
      end
    end)
  end

  defp part_text(_context, _method, {:text, text}), do: text

  defp part_text(context, _method, {kind, member}) when kind in [:field, :property],
    do: CodeValues.field_text(context, member)

  defp part_text(context, method, {:parameter, index}) do
    annotations = Enum.at(method.attributes["parameter_annotations"] || [], index) || []

    case Java.find(context.java, annotations, @value) do
      [a | _] -> Java.string(a, "value")
      [] -> nil
    end
  end

  defp part_text(_context, _method, _unknown), do: nil

  # Stub beans: the stub class each returns, with the channel beans it is
  # built on.
  defp stubs(beans, parsed, channels) do
    for {class, m} <- beans,
        code = code(parsed[class.key], m),
        code != nil,
        stub = m.attributes["returns"],
        Enum.any?(code.calls, &builds?(&1, stub)),
        do: %{
          bean: Registrations.bean_name(m),
          type: stub,
          channels: stub_channels(m, code, channels)
        }
  end

  defp builds?({_, name, descriptor}, stub),
    do: name in @stub_factories and String.ends_with?(descriptor, ")L#{slashed(stub)};")

  defp slashed(class), do: String.replace(class, ".", "/")

  defp stub_channels(method, code, channels) do
    names = method.attributes["parameter_names"] || []
    annotations = method.attributes["parameter_annotations"] || []

    params =
      for {type, i} <- Enum.with_index(method.attributes["parameters"] || []),
          type in @channel_types,
          point = %{
            "name" => Enum.at(names, i),
            "type" => type,
            "annotations" => Enum.at(annotations, i) || []
          },
          bean <- Registrations.injected(channels, point, &assignable?/2),
          do: bean

    owner = method.key |> String.split("#", parts: 2) |> hd()

    called =
      for {^owner, name, descriptor} <- code.calls,
          c <- channels,
          Java.signature(c.method) == name <> descriptor,
          String.starts_with?(c.method.key, owner <> "#"),
          do: c.bean

    Enum.uniq(params ++ called)
  end

  # The channel beans that a call of a stub of class `stub` goes through:
  # those injected where the class builds stubs of the service itself, and
  # those of the stub beans injected of that class.
  defp channels_of(parsed, points, stub, channels, stubs) do
    outer = stub |> String.split("$", parts: 2) |> hd()

    builds =
      parsed != nil and
        Enum.any?(parsed.methods, fn m ->
          Enum.any?(m.calls, fn {owner, name, _} -> owner == outer and name in @stub_factories end)
        end)

    injected_channels =
      if builds,
        do:
          for(p <- points, bean <- Registrations.injected(channels, p, &assignable?/2), do: bean),
        else: []

    injected_stubs =
      for p <- points,
          p["type"] == stub,
          bean <- Registrations.injected(stubs, p, fn _, _ -> false end),
          s <- stubs,
          s.bean == bean,
          channel <- s.channels,
          do: channel

    Enum.uniq(injected_channels ++ injected_stubs)
  end

  defp assignable?("io.grpc.Channel", "io.grpc.ManagedChannel"), do: true
  defp assignable?(_point, _bean), do: false
end
