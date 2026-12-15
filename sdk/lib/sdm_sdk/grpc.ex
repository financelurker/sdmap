# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSdk.Grpc do
  @moduledoc """
  Helpers for the abstractions that the specification defines for the
  technology `grpc` (`spec/docs/technologies/grpc.md`, "Abstractions"),
  so that every analyzer that links gRPC services builds them the same
  way and arrives at the same ids.
  """

  alias SdmSdk.{Element, Link}

  @doc """
  The key of the service component of a class: `grpc <class name>`.

      iex> SdmSdk.Grpc.service_key("org.example.GreeterService")
      "grpc org.example.GreeterService"
  """
  @spec service_key(String.t()) :: String.t()
  def service_key(class), do: "grpc " <> class

  @doc """
  The service components for the `exposes` links among `links` that lead
  to `grpc` operations, with their `represents` links.

  There is one component per class that declares exposing methods. Its
  attribute `grpc` holds the `services` of the gRPC methods they serve,
  sorted. It represents the component that represents the class (such as
  a Spring bean), if `existing` has one, else the class: a service
  implementation is the service as a whole. `by_id` holds the elements of
  the map so far together with the new operations; `existing` are the
  links of the map so far, together with those of the caller's new
  components. A component that the map already has is not created again,
  and what something already represents gets no second `represents`
  link. The result is sorted.
  """
  @spec services(Element.t(), [Link.t()], %{String.t() => Element.t()}, [Link.t()]) ::
          {[Element.t()], [Link.t()]}
  def services(artifact, links, by_id, existing) do
    representers =
      for l <- existing, l.type == "represents", into: %{}, do: {l.to, l.from}

    exposing =
      for l <- links,
          l.type == "exposes",
          %{type: "method", parent: parent} <- [by_id[l.from]],
          %{type: "class"} = class <- [by_id[parent]],
          %{attributes: %{"contract" => %{"technology" => "grpc", "address" => address}}} <-
            [by_id[l.to]],
          uniq: true,
          do: {class, address |> String.split("/") |> hd()}

    groups =
      exposing
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort_by(fn {class, _} -> class.key end)

    results =
      for {class, services} <- groups, do: service(artifact, class, services, by_id, representers)

    {Enum.flat_map(results, &elem(&1, 0)), Enum.flat_map(results, &elem(&1, 1))}
  end

  defp service(artifact, class, services, by_id, representers) do
    component =
      Element.new("component", artifact.source, service_key(class.key),
        name: class.name,
        parent: artifact.id,
        layers: ["grpc"],
        attributes: %{
          "framework" => "grpc",
          "stereotypes" => ["grpc_service"],
          "grpc" => %{"services" => services |> Enum.uniq() |> Enum.sort()}
        }
      )

    target = represented_target(class, by_id, representers)

    represents =
      if target == nil or target == component.id or Map.has_key?(representers, target),
        do: [],
        else: [Link.new("represents", component.id, target)]

    {if(Map.has_key?(by_id, component.id), do: [], else: [component]), represents}
  end

  # The bean of the class, if a component represents it, else the class;
  # nil if something else represents the class.
  defp represented_target(class, by_id, representers) do
    case representers[class.id] do
      nil -> class.id
      from -> if match?(%{type: "component"}, by_id[from]), do: from, else: nil
    end
  end
end
