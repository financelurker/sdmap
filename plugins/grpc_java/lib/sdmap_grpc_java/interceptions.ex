# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapGrpcJava.Interceptions do
  @moduledoc """
  The interceptors that plain grpc-java code applies, by the objects that
  it hands to the calls that apply them (`SdmapJavaFlow.sites/4`):

    * `ServerInterceptors.intercept(service, interceptors…)`: server
      interceptors of that service, also where it is handed over as its
      `bindService()` or already with other interceptors, with `order` (the
      last one runs first, so it gets 0)
    * `intercept(…)` on a server builder: server interceptors of every
      service of the server
    * `ClientInterceptors.intercept(channel, interceptors…)` and
      `intercept(…)` on a channel builder: client interceptors of the
      channels that the method builds, with `order` for the former

  An interceptor is a class whose ancestors (`SdmapGrpcJava.Code.ancestors/2`)
  include `io.grpc.ServerInterceptor` or `io.grpc.ClientInterceptor`.
  """

  alias SdmapGrpcJava.Code
  alias SdmapSdk.Element

  @server_interceptors "io.grpc.ServerInterceptors"
  @interceptors %{
    "server" => "io.grpc.ServerInterceptor",
    "client" => "io.grpc.ClientInterceptor"
  }

  @typedoc """
  An interceptor (its class) that a method applies: to the services of a
  class, to all of the server, or to the channels that the method builds.
  """
  @type t :: %{
          method: Element.t(),
          interceptor: String.t(),
          side: String.t(),
          scope: :server | :channels | {:service, String.t()},
          order: non_neg_integer() | nil
        }

  @doc "Whether a class with the name `owner` and a method `name` applies interceptors."
  @spec applies?(String.t(), String.t()) :: boolean()
  def applies?(owner, name), do: name == "intercept" and scope(owner) != nil

  @doc """
  The interceptors that `methods` apply, method by method. `types`
  has the super class and the interfaces of each class.
  """
  @spec read(SdmapJavaFlow.context(), [Element.t()], %{
          String.t() => {String.t() | nil, [String.t()]}
        }) :: [t()]
  def read(flow, methods, types) do
    for method <- methods,
        nodes = method.attributes["control_flow"]["nodes"],
        by_number = List.to_tuple(nodes),
        {%{"kind" => "call", "method" => key, "from" => from} = node, at} <-
          Enum.with_index(nodes),
        [owner, "intercept(" <> _] <- [String.split(key, "#", parts: 2)],
        {side, kind} <- List.wrap(scope(owner)),
        node = Map.put(node, "at", at),
        found <- applied(flow, method, node, from, kind, by_number),
        implements?(found.interceptor, side, types),
        uniq: true,
        do: Map.merge(found, %{method: method, side: side})
  end

  # What an `intercept` call of `owner` applies: the side of the
  # interceptors, and to what.
  defp scope(@server_interceptors), do: {"server", :service}
  defp scope("io.grpc.ClientInterceptors"), do: {"client", :channel}

  defp scope(owner) do
    cond do
      String.ends_with?(owner, "ServerBuilder") -> {"server", :server}
      String.ends_with?(owner, ["ChannelBuilder", "ChannelBuilder2"]) -> {"client", :channels}
      true -> nil
    end
  end

  defp applied(flow, method, node, [service | _], :service, nodes) do
    services = SdmapJavaFlow.sites(flow, method, given(node, service(service, nodes)), 0)

    for {interceptor, order} <- interceptors(flow, method, node, 1),
        service <- services,
        service.class != nil and together?(service, interceptor, node, method),
        do: %{interceptor: interceptor.class, scope: {:service, service.class}, order: order}
  end

  defp applied(flow, method, node, _from, :channel, _nodes) do
    for {interceptor, order} <- interceptors(flow, method, node, 1),
        do: %{interceptor: interceptor.class, scope: :channels, order: order}
  end

  defp applied(flow, method, node, _from, scope, _nodes) do
    for {interceptor, _order} <- interceptors(flow, method, node, 0),
        do: %{interceptor: interceptor.class, scope: scope, order: nil}
  end

  # The interceptors in the arguments from `index` on, each with the number
  # of those that run before it.
  defp interceptors(flow, method, node, index) do
    groups = SdmapJavaFlow.elements(flow, method, node, index)
    last = length(groups) - 1

    for {sites, i} <- Enum.with_index(groups),
        site <- sites,
        site.class != nil,
        do: {site, last - i}
  end

  # The implementation behind a service definition: what `bindService()` is
  # called on, and what other interceptors were applied to.
  defp service(%{"node" => n} = origin, nodes) do
    case elem(nodes, n) do
      %{"kind" => "call", "method" => @server_interceptors <> "#intercept(" <> _, "from" => from} ->
        service(hd(from), nodes)

      %{"kind" => "call", "method" => key, "on" => on} ->
        if String.contains?(key, "#bindService()"), do: service(on, nodes), else: origin

      _ ->
        origin
    end
  end

  defp service(origin, _nodes), do: origin

  defp given(node, origin), do: Map.put(node, "from", [origin])

  # Where callers hand over both the service and the interceptor, each
  # caller's go together.
  defp together?(service, interceptor, node, method) do
    here = {method.id, node["at"]}
    places = for s <- [service, interceptor], do: {s.method.id, s.node}
    here in places or match?([same, same], places)
  end

  defp implements?(class, side, types),
    do: @interceptors[side] in Code.ancestors(class, types)
end
