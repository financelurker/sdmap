# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapGrpcSpring.Uses do
  @moduledoc """
  The gRPC methods that grpc-spring (`net.devh`) services expose and its
  clients request, found in what the `jar` and `grpc_java` analyzers
  recorded: annotations, fields and parameters of the artifact's own
  classes, and the `grpc_java` enrichments (`grpc.role:
  "implementation"` on implementing methods, `grpc.requests` on methods
  that call stubs). No class file is read.

    * **Services:** the implementing methods of a class annotated
      `@GrpcService` (`net.devh.boot.grpc.server.service`), or of the
      class that a `@GrpcService` bean method returns.
    * **Clients:** the calls of a stub that grpc-spring injects. The client
      name comes from the class's own injection points of the stub's type
      (`@GrpcClient("name")` on a field, a setter or a parameter); else,
      if the class builds stubs of the same generated service on an
      injected channel (`@GrpcClient` on a `Channel`), from those
      channels; else from the `@GrpcClientBean`s (also inside
      `@GrpcClientBeans`) that declare a bean of the stub's type. If a
      class has several such names, the bytecode does not tell which one
      a call uses: each gets a use, marked heuristic.

  A method that an earlier analyzer already linked to the same gRPC
  method gets no use here (see `SdmapGrpcSpring.Analyzer`).
  """

  alias SdmapSdk.{Element, Link}

  @service "net.devh.boot.grpc.server.service.GrpcService"
  @client "net.devh.boot.grpc.client.inject.GrpcClient"
  @client_bean "net.devh.boot.grpc.client.inject.GrpcClientBean"
  @client_beans "net.devh.boot.grpc.client.inject.GrpcClientBeans"
  @channels ~w(io.grpc.Channel io.grpc.ManagedChannel)
  @stub_factories ~w(newStub newBlockingStub newBlockingV2Stub newFutureStub)

  @typedoc "A gRPC method as `grpc_java` records it: its `address` and `streaming`."
  @type rpc :: %{String.t() => String.t()}

  @typedoc """
  A use of a gRPC method: the method element, the link type, the gRPC
  method, the client name (`nil` for a service), whether it was found by
  a heuristic and, for a client, what `grpc_java` recorded of its stub calls:
  their places, and whether they wait.
  """
  @type use :: %{
          required(:method) => Element.t(),
          required(:link) => String.t(),
          required(:rpc) => rpc(),
          required(:client) => String.t() | nil,
          required(:heuristic) => boolean(),
          optional(:found) => map()
        }

  @doc """
  Annotation types of grpc-spring, for telling whether an artifact uses it.
  """
  @spec annotation_types() :: [String.t()]
  def annotation_types, do: [@service, @client, @client_bean, @client_beans]

  @doc """
  The uses among the `elements` of one artifact (the artifact's own
  classes and their methods), sorted. `links` are the links of earlier
  analyzers; `by_id` finds their targets.
  """
  @spec find([Element.t()], [Link.t()], %{SdmapSpec.Id.t() => Element.t()}) :: [use()]
  def find(elements, links, by_id) do
    classes =
      elements
      |> Enum.filter(&(&1.type == "unit" and not Map.has_key?(&1.attributes, "origin")))
      |> Enum.sort_by(& &1.key)

    class_ids = MapSet.new(classes, & &1.id)

    methods_of =
      elements
      |> Enum.filter(&(&1.type == "function" and MapSet.member?(class_ids, &1.parent)))
      |> Enum.sort_by(& &1.key)
      |> Enum.group_by(& &1.parent)

    index = %{
      classes: classes,
      by_key: Map.new(classes, &{&1.key, &1}),
      methods_of: methods_of
    }

    linked = linked(links, by_id)

    (services(index) ++ clients(index))
    |> Enum.reject(&MapSet.member?(linked, {&1.method.id, &1.rpc["address"]}))
    |> Enum.uniq()
    |> Enum.sort_by(&{&1.rpc["address"], &1.method.key, &1.link, &1.client || ""})
  end

  # Methods that earlier analyzers already linked to a gRPC method.
  defp linked(links, by_id) do
    for l <- links,
        l.type in ["exposes", "requests"],
        %{attributes: %{"contract" => %{"technology" => "grpc", "address" => address}}} <-
          [by_id[l.to]],
        into: MapSet.new(),
        do: {l.from, address}
  end

  defp methods(index, class), do: Map.get(index.methods_of, class.id, [])

  ## Services

  defp services(index) do
    annotated = for c <- index.classes, annotated?(c, @service), do: c

    created =
      for c <- index.classes,
          m <- methods(index, c),
          annotated?(m, @service),
          %{} = returned <- [index.by_key[m.attributes["returns"]]],
          do: returned

    for class <- Enum.uniq(annotated ++ created),
        method <- methods(index, class),
        %{"role" => "implementation"} = grpc <- [method.attributes["grpc"]],
        do: %{
          method: method,
          link: "exposes",
          rpc: Map.take(grpc, ["address", "streaming", "request", "response"]),
          client: nil,
          heuristic: false
        }
  end

  ## Clients

  defp clients(index) do
    beans = client_beans(index.classes)

    for class <- index.classes,
        points = injection_points(index, class),
        built = built_outers(index, class),
        method <- methods(index, class),
        request <- get_in(method.attributes, ["grpc", "requests"]) || [],
        stub = request["stub"],
        is_binary(stub),
        names = client_names(stub, points, built, beans),
        name <- names,
        uniq: true,
        do: %{
          method: method,
          link: "requests",
          rpc: Map.take(request, ["address", "streaming", "request", "response"]),
          client: name,
          heuristic: length(names) > 1,
          found: Map.take(request, ["lines", "nodes", "synchronous"])
        }
  end

  defp client_names(stub, points, built, beans) do
    direct = for {^stub, name} <- points, uniq: true, do: name

    channels =
      if MapSet.member?(built, outer(stub)),
        do: for({type, name} <- points, type in @channels, uniq: true, do: name),
        else: []

    declared = for {^stub, name} <- beans, uniq: true, do: name

    cond do
      direct != [] -> Enum.sort(direct)
      channels != [] -> Enum.sort(channels)
      true -> Enum.sort(declared)
    end
  end

  # Where grpc-spring injects into a class: `{type, client name}` for each
  # `@GrpcClient` field, setter parameter and parameter.
  defp injection_points(index, class) do
    fields =
      for f <- class.attributes["fields"] || [],
          name <- client_values(f["annotations"]),
          do: {f["type"], name}

    methods = methods(index, class)

    setters =
      for m <- methods,
          name <- client_values(m.attributes["annotations"]),
          type <- m.attributes["parameters"] || [],
          do: {type, name}

    parameters =
      for m <- methods,
          {annotations, type} <-
            Enum.zip(
              m.attributes["parameter_annotations"] || [],
              m.attributes["parameters"] || []
            ),
          name <- client_values(annotations),
          do: {type, name}

    fields ++ setters ++ parameters
  end

  defp client_values(annotations) do
    for %{"type" => @client, "values" => %{"value" => name}} <- annotations || [],
        is_binary(name),
        do: name
  end

  # The stub beans that `@GrpcClientBean` declares: `{stub, client name}`.
  defp client_beans(classes) do
    for class <- classes,
        a <- class.attributes["annotations"] || [],
        bean <- bean_annotations(a),
        %{"clazz" => %{"class" => stub}, "client" => client} <- [bean["values"]],
        name <- client_values([client]),
        uniq: true,
        do: {stub, name}
  end

  defp bean_annotations(%{"type" => @client_bean} = a), do: [a]

  defp bean_annotations(%{"type" => @client_beans, "values" => %{"value" => beans}})
       when is_list(beans),
       do: for(%{"type" => @client_bean} = b <- beans, do: b)

  defp bean_annotations(_annotation), do: []

  # The generated outer classes whose stubs a class builds with a stub
  # factory (`GreeterGrpc.newBlockingStub(channel)`), from the calls in
  # its methods' control flow.
  defp built_outers(index, class) do
    for m <- methods(index, class),
        %{"method" => called} <- get_in(m.attributes, ["control_flow", "nodes"]) || [],
        [owner, rest] <- [String.split(called, "#", parts: 2)],
        rest |> String.split("(") |> hd() |> then(&(&1 in @stub_factories)),
        into: MapSet.new(),
        do: owner
  end

  defp outer(stub), do: stub |> String.split("$", parts: 2) |> hd()

  defp annotated?(element, type),
    do: Enum.any?(element.attributes["annotations"] || [], &(&1["type"] == type))
end
