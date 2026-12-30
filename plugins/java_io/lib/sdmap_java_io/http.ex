# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo.Http do
  @moduledoc """
  Analyzer `java_http`: the operations that code requests with the HTTP clients of
  the JDK itself, as `operation` contracts of the technology
  [`http`](../../../../spec/docs/technologies/http.md).

      http.send(HttpRequest.newBuilder(uri).POST(body).build(), ofString()); // POST
      new URL("http://shop/orders").openStream();                            // GET

      var c = (HttpURLConnection) new URL(url).openConnection();
      c.setRequestMethod("PUT");
      c.getResponseCode();                                                   // PUT

  The URL and the method are read from the bytecode and followed through the methods
  of the artifact (`SdmapJavaFlow.Texts`), with the settings that the placeholders of
  the URL name (`SdmapSpringConfig.Http`).

  A connection makes its request once, where the code first asks for something of the
  answer, not where it is opened. `HttpClient.sendAsync` has `synchronous: false`. A
  URL that names no HTTP, such as `file:`, is no request.

  A request without a constant part of its URL gives the warning `unresolved_url`. Of
  a `URL` this is not said, since it may be one of a file.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJavaArchive.{Addresses, ClassFile, Others, Requests}
  alias SdmapJavaFlow.{CallPlaces, Texts}
  alias SdmapJavaIo.Analyzer
  alias SdmapReach.EveryWay
  alias SdmapSdk.{ControlFlow, Diagnostic, Element, Link}
  alias SdmapSpec.Contract
  alias SdmapSpringConfig.{Http, Values}

  @client "java.net.http.HttpClient"
  @connections ~w(java.net.URLConnection java.net.HttpURLConnection
                  javax.net.ssl.HttpsURLConnection)
  # What asks a connection for its answer.
  @answers ~w(getInputStream getResponseCode getResponseMessage getContent getContentType
              getContentLength getContentLengthLong getHeaderField getHeaderFields)
  @takes MapSet.new(
           [
             {@client, "send"},
             {@client, "sendAsync"},
             {"java.net.URL", "openStream"},
             {"java.net.URL", "getContent"}
           ] ++ for(c <- @connections, name <- @answers, do: {c, name})
         )
  @keys for {class, name} <- @takes, do: "#{class}##{name}("
  @asks for c <- @connections, do: c <> "#"

  @impl true
  def type, do: "java_http"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides, do: ["operation:http", "requests:http"]

  @doc "Reads the methods, and the operations found so far."
  @impl true
  def reads, do: ~w(artifact calls function library operation:http unit)

  @doc "Applies if a method makes a request with a client of the JDK."
  @impl true
  def applies?(input), do: Enum.any?(input.elements, &(&1.type == "function" and requests?(&1)))

  @impl true
  def validate_options(options) do
    errors =
      for key <- options |> Map.keys() |> Enum.sort(),
          do: {"/" <> key, "is not an option of the java_http analyzer"}

    if errors == [], do: :ok, else: {:error, errors}
  end

  @impl true
  def analyze(input),
    do: Others.with_reader(input.elements, input.read, &analyze(input, &1))

  defp analyze(input, others) do
    by_id = Map.new(input.elements, &{&1.id, &1})

    callers =
      input.links |> Enum.filter(&(&1.type == "calls")) |> Enum.group_by(& &1.to, & &1.from)

    using = Analyzer.using(input, &requests?/1)

    applications =
      using |> Enum.map(&elem(&1, 0)) |> Values.applications(input.elements, input.read)

    results =
      for {artifact, using, classes} <- using,
          {:ok, archive} <- [Analyzer.archive(artifact, classes, by_id, input.read, others)] do
        bundling = Map.get(applications, artifact.source, [])
        values = Values.read_archive(archive.bytes, archive.files, archive.prefix, bundling)
        archive |> found(using, callers, values) |> contribution(artifact, by_id)
      end

    {:ok, Analyzer.merge(results)}
  end

  defp requests?(method) do
    Enum.any?(ControlFlow.nodes(method.attributes["control_flow"]), fn node ->
      node["kind"] == "call" and String.starts_with?(node["method"] || "", @keys)
    end)
  end

  # What the calls request: `{kind, method, place, request}`.
  defp found(archive, using, callers, values) do
    texts = Analyzer.texts(archive, callers, &(Analyzer.field_text(archive, &1) != nil))
    archive = Map.put(archive, :texts, texts)

    calls =
      for {key, %{methods: methods}} <- using,
          {:ok, bytes} <- [Analyzer.class_bytes(archive, key)],
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: @takes)],
          m <- parsed.methods,
          method = methods["#{key}##{m.name}#{m.descriptor}"],
          method != nil,
          again = again(method),
          places = CallPlaces.read(method),
          site <- Texts.sites(texts, method, m),
          {_line, node} = at = CallPlaces.place(places, site),
          node not in again,
          {kind, value} = made(site),
          do: {kind, {method, at, value || [:unknown]}}

    Texts.placed(texts, calls, fn _kind, value ->
      {method, url} = Requests.read(value)

      if Addresses.anchored?(url),
        do: Http.requests(method || "GET", Analyzer.text(archive, url), [], values),
        else: [:unresolved]
    end)
  end

  defp made(%{call: {@client, name, _}, arguments: [request | _]}), do: {name, request}
  defp made(%{receiver: url}), do: {"url", url}

  # The nodes that ask a connection for more of an answer that is surely there.
  defp again(%{attributes: %{"control_flow" => flow}}) do
    asks =
      for {%{"on" => %{"node" => on}, "method" => key}, i} <- Enum.with_index(flow["nodes"]),
          String.starts_with?(key, @asks) and String.starts_with?(key, @keys),
          do: {on, i}

    for {_on, [_ | later] = nodes} <- Enum.group_by(asks, &elem(&1, 0), &elem(&1, 1)),
        i <- later,
        before?(flow, Enum.filter(nodes, &(&1 < i)), i),
        into: MapSet.new(),
        do: i
  end

  # Whether every way to a node passes one of `earlier`, which counts as asked for
  # also if it throws.
  defp before?(flow, earlier, i) do
    nodes =
      for {node, n} <- Enum.with_index(flow["nodes"]) do
        case node do
          _ when n == i -> %{"kind" => "final"}
          %{"kind" => "final"} -> %{"kind" => "merge"}
          _ -> node
        end
      end

    regions = for r <- flow["regions"], do: %{r | "nodes" => r["nodes"] -- earlier}
    EveryWay.passes?(%{flow | "nodes" => nodes, "regions" => regions}, earlier)
  end

  # ---- The links ----

  defp contribution(found, artifact, by_id) do
    links =
      for {kind, method, at, %{} = request} <- found do
        address = Contract.http_address(request.http_method, request.path)
        operation = operation(artifact, request, address)
        {operation, {method.id, operation.id}, {method, at, kind}}
      end

    operations =
      for {id, same} <- Enum.group_by(links, &elem(&1, 0).id, &elem(&1, 0)),
          not is_map_key(by_id, id),
          do: Enum.min_by(same, &{&1.name, &1.attributes})

    %{
      elements: Enum.sort_by(operations, & &1.id),
      links:
        links
        |> Enum.group_by(&elem(&1, 1), &elem(&1, 2))
        |> Enum.sort()
        |> Enum.map(&link/1),
      diagnostics:
        for(
          {kind, method, at, :unresolved} <- found,
          kind != "url",
          uniq: true,
          do: unresolved(method, elem(at, 0))
        )
    }
  end

  defp link({{from, to}, [{method, _, _} | _] = calls}) do
    attributes =
      Texts.put_places(%{"heuristic" => true}, Enum.map(calls, &elem(&1, 1)), method)

    later? = Enum.all?(calls, &match?({_, _, "sendAsync"}, &1))

    Link.new(
      "requests",
      from,
      to,
      if(later?, do: Map.put(attributes, "synchronous", false), else: attributes)
    )
  end

  defp operation(artifact, %{namespace: namespace} = request, address) do
    attributes = %{
      "contract" => Contract.attribute("call", "http", namespace, address),
      "http" => %{"method" => request.http_method, "path" => request.path}
    }

    from =
      request.resolved_from
      |> Enum.uniq()
      |> Enum.sort_by(&{&1["part"], &1["key"], &1["file"], &1["profile"]})

    Element.new("operation", artifact.source, Contract.key("http", namespace, address),
      name: request.http_method <> " " <> request.path,
      parent: artifact.id,
      layers: ["clients"],
      attributes: if(from == [], do: attributes, else: Map.put(attributes, "resolved_from", from))
    )
  end

  defp unresolved(method, line) do
    at = if line, do: " (line #{line})", else: ""

    Diagnostic.warning(
      :unresolved_url,
      "#{method.key}#{at}: the URL of an HTTP request has no constant part, so its operation is not known",
      %{"source" => method.source, "item" => "artifact", "element" => method.id}
    )
  end
end
