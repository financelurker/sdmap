# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Clients do
  @moduledoc """
  Declarative HTTP clients of Spring Cloud OpenFeign and the remote
  endpoints they request.

  A Feign client is an interface annotated `@FeignClient`. Its service is
  the annotation's `name` or `value`, or else its `url`, taken as written
  (a `${…}` placeholder stays as text). Each method with a Spring MVC
  request mapping (`@RequestMapping`, `@GetMapping`, …), its own or
  inherited from a super interface, requests one remote endpoint per HTTP
  method and path: the annotation's `path`, the interface's
  `@RequestMapping` and the method's path, joined.
  """

  alias SdmapSpring.{Java, Web}
  alias SdmapSpringConfig.Http

  @feign_client "org.springframework.cloud.openfeign.FeignClient"

  @typedoc "A remote endpoint: service, HTTP method, path, and the requesting methods."
  @type remote :: %{
          service: String.t(),
          http_method: String.t(),
          path: String.t(),
          methods: [SdmapSdk.Element.t()]
        }

  @doc "The remote endpoints that the Feign clients among `classes` request, sorted."
  @spec remote_endpoints(Java.t(), [SdmapSdk.Element.t()]) :: [remote()]
  def remote_endpoints(java, classes) do
    found =
      for class <- classes,
          [client | _] <- [Java.find(java, Java.annotations(class), @feign_client)],
          service = service(client),
          service != nil,
          base = base(java, class, client),
          method <- client_methods(java, class),
          {http, path, _, _} <- Web.method_endpoints(java, Java.annotations(method), base),
          do: {{service, http, path}, method}

    found
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {{service, http, path}, methods} ->
      %{
        service: service,
        http_method: http,
        path: path,
        methods: methods |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.key)
      }
    end)
    |> Enum.sort_by(&{&1.service, &1.path, &1.http_method})
  end

  defp service(client),
    do: Java.string(client, "name") || Java.string(client, "value") || Java.string(client, "url")

  defp base(java, class, client) do
    mapping = Web.class_mapping(java, class)
    prefix = Java.string(client, "path") || ""
    %{mapping | paths: Enum.map(mapping.paths, &Http.join(prefix, &1))}
  end

  # The mapped methods of the interface and its super interfaces, each
  # signature once, the nearest first.
  defp client_methods(java, class) do
    for type <- Java.hierarchy(java, class),
        m <- Java.methods(java, type),
        Web.mapped?(java, m),
        reduce: {[], MapSet.new()} do
      {acc, seen} ->
        signature = Java.signature(m)

        if MapSet.member?(seen, signature),
          do: {acc, seen},
          else: {[m | acc], MapSet.put(seen, signature)}
    end
    |> elem(0)
    |> Enum.reverse()
  end
end
