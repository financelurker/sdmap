# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapGrpcJava.Fallback do
  @moduledoc """
  The analyzer `grpc_fallback`: a request for each gRPC stub call that no
  other analyzer links, so that the call still leads to the code that may
  serve it.

  `grpc_java` records on each method the gRPC methods it calls on stubs
  (`grpc.requests`). Where the code or a framework names the channel, its
  analyzer links the request in the namespace of the channel's target.
  Where none does (a channel from a bean, a parameter or a factory of
  another class, a target that is not a constant), this analyzer runs
  after them all and links the method, for each called gRPC method that
  it has no `requests` link to in any namespace, to that gRPC method in
  the unknown namespace (`null`): `requests` with `heuristic: true` and
  the `lines` of the stub calls. A gRPC method of unknown namespace meets
  those of the same address in any namespace (the specification's
  "Matching contracts"), so the request reaches each service of the map
  that serves the method, as a possibility.

  The `operation` has the key that `grpc_java` gives a gRPC method of
  unknown namespace, and `carries` its messages where their `data_type`
  elements are there. An application and the JARs that only it bundles have
  one of each (`SdmapJavaArchive.Applications`): in the source of the calling
  method, or in the application if several of them call it.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJavaArchive.{Applications, Unreadable}
  alias SdmapSdk.{Analyzer.Contribution, Element, Link}
  alias SdmapSpec.Contract
  alias SdmapSpringConfig.Values

  @impl true
  def type, do: "grpc_fallback"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["grpc_java"]

  @impl true
  def provides, do: []

  @doc """
  Links the calls of gRPC stubs that no other analyzer linked, after all
  analyzers that link gRPC requests.
  """
  @impl true
  def fills, do: ["carries:grpc", "operation:grpc", "requests:grpc"]

  @impl true
  def reads, do: ["artifact", "data_type", "function", "function.grpc", "library"]

  @doc "Applies if a method calls gRPC methods on stubs."
  @impl true
  def applies?(input), do: Enum.any?(input.elements, &requests?/1)

  @impl true
  def validate_options(options) when map_size(options) == 0, do: :ok

  def validate_options(options),
    do:
      {:error,
       for(
         key <- options |> Map.keys() |> Enum.sort(),
         do: {"/" <> key, "is not an option of the grpc_fallback analyzer"}
       )}

  @impl true
  def analyze(input), do: Unreadable.analyze(input, &analyzed/1)

  defp analyzed(input) do
    linked = linked(input.links, Map.new(input.elements, &{&1.id, &1}))
    by_source = Enum.group_by(input.elements, & &1.source)
    artifacts = for e <- input.elements, e.type == "artifact", do: e
    applications = Values.applications(artifacts, input.elements, input.read)

    results =
      for group <- Applications.groups(artifacts, applications) do
        elements = Enum.flat_map(group, &Map.get(by_source, &1.source, []))
        requests(group, elements, linked)
      end

    links = Enum.flat_map(results, & &1.links)

    {:ok,
     %Contribution{
       elements: results |> Enum.flat_map(& &1.elements) |> Enum.sort_by(& &1.id),
       links: links |> Enum.uniq_by(&Link.sort_key/1) |> Enum.sort_by(&Link.sort_key/1),
       enrichments: [],
       diagnostics: []
     }}
  end

  # The requests of the methods of an application and the JARs that only it bundles.
  defp requests([artifact | _] = group, elements, linked) do
    found =
      for method <- elements,
          requests?(method),
          request <- method.attributes["grpc"]["requests"],
          address = request["address"],
          is_binary(address) and String.contains?(address, "/"),
          not MapSet.member?(linked, {method.id, address}),
          do: {method, request}

    by_id = elements |> Map.new(&{&1.id, &1}) |> Map.merge(Applications.known(group, elements))

    # Operations that an earlier analyzer made are linked to, not made again.
    operations =
      found
      |> Enum.uniq_by(fn {_, request} -> request["address"] end)
      |> Enum.map(fn {_, request} -> {operation(artifact, request), request} end)
      |> Enum.reject(fn {op, _} -> Map.has_key?(by_id, op.id) end)

    links =
      for {method, request} <- found do
        op = SdmapSpec.Id.element_id("operation", artifact.source, key(request["address"]))
        Link.new("requests", method.id, op, attributes(request))
      end

    carries =
      for {op, request} <- operations,
          link <- SdmapSdk.Grpc.carries(op, request["request"], request["response"], by_id),
          do: link

    result = %{
      elements: Enum.map(operations, &elem(&1, 0)),
      links: links ++ carries,
      enrichments: [],
      diagnostics: []
    }

    Applications.settle(result, Applications.origins(result, group, by_id), by_id)
  end

  defp requests?(%Element{type: "function", attributes: %{"grpc" => %{"requests" => [_ | _]}}}),
    do: true

  defp requests?(_element), do: false

  # The methods and the addresses of the gRPC methods they request.
  defp linked(links, by_id) do
    for %Link{type: "requests", from: from, to: to} <- links,
        %Element{attributes: %{"contract" => %{"technology" => "grpc", "address" => a}}} <-
          [by_id[to]],
        into: MapSet.new(),
        do: {from, a}
  end

  defp attributes(request),
    do: Link.join_places(%{"heuristic" => true}, [request])

  defp key(address), do: Contract.key("grpc", nil, address)

  defp operation(artifact, request),
    do: SdmapSdk.Grpc.operation(artifact, nil, request["address"], request["streaming"])
end
