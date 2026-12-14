# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.HttpClients do
  @moduledoc """
  HTTP requests that an artifact makes through Spring's HTTP clients.

    * **HTTP interfaces** (`@HttpExchange`): an interface annotated
      `@HttpExchange` whose methods are annotated `@GetExchange`,
      `@PostExchange`, `@PutExchange`, `@DeleteExchange`,
      `@PatchExchange` or `@HttpExchange` (with `method`). The path is
      the interface's path (`value`) and the method's, joined; the
      interface's `url`, if it is an absolute URL (after placeholders are
      resolved), gives the namespace and a path prefix. These requests
      are read from the annotations and are exact.
    * **`RestTemplate`** (`getForObject`, `postForEntity`, `exchange` with
      an `HttpMethod` constant, …), **`RestClient`** and **`WebClient`**
      (`get()`, `post()`, `method(HttpMethod.X)`, then `uri("…")`): found
      in the bytecode with `SdmJavaArchive.ClassFile.call_sites/2`, from
      the string constant passed as URL. These requests are heuristic.

  A relative URL is joined to the class's base URL: the string passed to
  `RestClient.builder().baseUrl(…)`, `RestClient.create(…)`,
  `WebClient.builder().baseUrl(…)`, `WebClient.create(…)` or
  `RestTemplateBuilder.rootUri(…)` in the same class, or, if that is not
  a constant, the one `@Value` expression of the class (on a field or a
  parameter) that resolves to a URL. A class without base URL uses the
  artifact's, if the artifact has exactly one. The namespace of a request
  is the host of its URL, so that a request to `http://shop/…` meets the
  operations of the application named `shop`.

  Placeholders are resolved with `SdmSpring.ConfigValues`, one request
  per distinct value over the profiles. Only the host and the path of a
  URL are used, never its user info, query or fragment
  (`SdmSpec.ConfigValue.url/1`).
  """

  alias SdmJavaArchive.ClassFile
  alias SdmSpec.ConfigValue
  alias SdmSpring.{ConfigValues, Java, Web}

  @rest_client "org.springframework.web.client.RestClient"
  @web_client "org.springframework.web.reactive.function.client.WebClient"
  @rest_template "org.springframework.web.client.RestTemplate"
  @rest_operations "org.springframework.web.client.RestOperations"
  @template_builder "org.springframework.boot.web.client.RestTemplateBuilder"
  @exchange "org.springframework.web.service.annotation."

  @template_methods %{
    "getForObject" => "GET",
    "getForEntity" => "GET",
    "headForHeaders" => "HEAD",
    "postForObject" => "POST",
    "postForEntity" => "POST",
    "postForLocation" => "POST",
    "put" => "PUT",
    "patchForObject" => "PATCH",
    "delete" => "DELETE",
    "optionsForAllow" => "OPTIONS",
    "exchange" => nil,
    "execute" => nil
  }
  @fluent_verbs ~w(get head post put patch delete options method)
  @uri_specs ~w(UriSpec RequestHeadersUriSpec RequestBodyUriSpec)
  @exchange_methods %{
    "GetExchange" => "GET",
    "PostExchange" => "POST",
    "PutExchange" => "PUT",
    "PatchExchange" => "PATCH",
    "DeleteExchange" => "DELETE",
    "HttpExchange" => nil
  }
  @http_methods ~w(GET HEAD POST PUT PATCH DELETE OPTIONS TRACE)

  # Bytes that a class file calling one of the clients contains.
  @markers [
    "org/springframework/web/client/Rest",
    "org/springframework/web/reactive/function/client/WebClient",
    "org/springframework/boot/web/client/RestTemplateBuilder"
  ]

  @typedoc """
  A request: HTTP method, namespace (or `nil`), path (with the base
  URL's path), the requesting method, whether it was found by a
  heuristic, and the configuration values used (`part`, `key`, `file`,
  `profile`).
  """
  @type request :: %{
          http_method: String.t(),
          namespace: String.t() | nil,
          path: String.t(),
          method: SdmSdk.Element.t(),
          heuristic: boolean(),
          resolved_from: [map()]
        }

  @typedoc "Reads the class file of a class: its bytes, or why not."
  @type read :: (SdmSdk.Element.t() -> {:ok, binary()} | {:error, term()})

  @doc """
  The requests of the HTTP clients among `classes`, and the placeholders
  that could not be resolved, each with the class it is in.
  """
  @spec requests(Java.t(), [SdmSdk.Element.t()], read(), ConfigValues.t()) ::
          {[request()], [{SdmSdk.Element.t(), String.t(), term()}]}
  def requests(java, classes, read, values) do
    parsed =
      for class <- classes,
          {:ok, bytes} <- [read.(class)],
          :binary.match(bytes, @markers) != :nomatch,
          {:ok, c} <- [ClassFile.parse(bytes)],
          do: {class, c}

    bases = Map.new(parsed, fn {class, c} -> {class.id, base_texts(java, class, c)} end)
    shared = bases |> Map.values() |> List.flatten() |> Enum.uniq()
    shared = if length(shared) == 1, do: shared, else: []

    code =
      for {class, c} <- parsed,
          texts =
            (case bases[class.id] do
               [] -> shared
               own -> own
             end),
          request <- class_requests(java, class, c, texts, values),
          do: request

    {exchanged, problems} = exchange_requests(java, classes, values)
    {requests, more} = Enum.split_with(code ++ exchanged, &is_map/1)
    {requests, problems ++ more}
  end

  ## Bytecode

  defp base_texts(java, class, parsed) do
    targets = [
      {@rest_client <> "$Builder", "baseUrl"},
      {@rest_client, "create"},
      {@web_client <> "$Builder", "baseUrl"},
      {@web_client, "create"},
      {@template_builder, "rootUri"}
    ]

    sites = for m <- parsed.methods, site <- ClassFile.call_sites(m, targets), do: site

    texts =
      Enum.flat_map(sites, fn
        %{strings: [text | _]} -> [text]
        %{strings: []} -> value_expressions(java, class)
      end)

    case Enum.uniq(texts) do
      [_] = one -> one
      _ -> []
    end
  end

  # The `@Value` expressions of a class's fields and of its methods'
  # parameters (such as a constructor's).
  defp value_expressions(java, class) do
    value = "org.springframework.beans.factory.annotation.Value"
    fields = for f <- Map.get(class.attributes, "fields", []), do: f["annotations"] || []

    params =
      for m <- Java.methods(java, class),
          annotations <- Map.get(m.attributes, "parameter_annotations", []),
          do: annotations

    for annotations <- fields ++ params,
        a <- Java.find(java, annotations, value),
        text = Java.string(a, "value"),
        text != nil,
        uniq: true,
        do: text
  end

  defp class_requests(java, class, parsed, base_texts, values) do
    methods = Map.new(Java.methods(java, class), &{&1.key, &1})

    for m <- parsed.methods,
        element = methods["#{class.key}##{m.name}#{m.descriptor}"],
        element != nil,
        {http, url} <- template_calls(m) ++ fluent_calls(m),
        result <- resolve(http, url, base_texts, values, class) do
      with %{} = r <- result, do: Map.merge(r, %{method: element, heuristic: true})
    end
  end

  defp template_calls(m) do
    targets =
      for owner <- [@rest_template, @rest_operations],
          name <- Map.keys(@template_methods),
          do: {owner, name}

    for %{call: {_, name, _}, strings: [url | _]} = site <- ClassFile.call_sites(m, targets),
        do: {Map.fetch!(@template_methods, name) || field_method(site.fields), url}
  end

  # `client.get().uri("…")`: each `uri` call with the HTTP method of the
  # verb before it.
  defp fluent_calls(m) do
    verbs = for owner <- [@rest_client, @web_client], v <- @fluent_verbs, do: {owner, v}

    uris =
      for owner <- [@rest_client, @web_client],
          spec <- @uri_specs,
          do: {owner <> "$" <> spec, "uri"}

    m
    |> ClassFile.call_sites(verbs ++ uris)
    |> Enum.reduce({nil, []}, fn
      %{call: {_, "uri", _}, strings: [url | _]}, {http, acc} when http != nil ->
        {nil, [{http, url} | acc]}

      %{call: {_, "uri", _}}, {_http, acc} ->
        {nil, acc}

      %{call: {_, "method", _}} = site, {_, acc} ->
        {field_method(site.fields), acc}

      %{call: {_, verb, _}}, {_, acc} ->
        {String.upcase(verb), acc}
    end)
    |> elem(1)
    |> Enum.reverse()
  end

  defp field_method(fields) do
    Enum.find_value(fields, "ANY", fn
      {"org.springframework.http.HttpMethod", name, _} when name in @http_methods -> name
      _ -> nil
    end)
  end

  ## HTTP interfaces

  defp exchange_requests(java, classes, values) do
    results =
      for class <- classes,
          [exchange | _] <- [
            Java.find(java, Java.annotations(class), @exchange <> "HttpExchange")
          ],
          prefix = Java.string(exchange, "value") || "",
          base = Java.string(exchange, "url"),
          m <- Java.methods(java, class),
          {http, path} <- exchange_methods(java, m),
          result <- resolve(http, Web.join(prefix, path), List.wrap(base), values, class) do
        with %{} = r <- result, do: Map.merge(r, %{method: m, heuristic: false})
      end

    {results, []}
  end

  defp exchange_methods(java, method) do
    for {name, http} <- Enum.sort(@exchange_methods),
        a <- Java.find(java, Java.annotations(method), @exchange <> name),
        http = http || Java.string(a, "method"),
        http != nil,
        do: {String.upcase(http), Java.string(a, "value") || Java.string(a, "url") || ""}
  end

  ## Addresses

  # The requests to `url`, joined to the base URL if relative: one per
  # distinct result over the profiles. Unresolved placeholders give a
  # problem and the URL as written.
  defp resolve(http, url, base_texts, values, class) do
    {urls, problems} = candidates(url, values, class)

    bases =
      case base_texts do
        [text] -> text |> candidates(values, class) |> elem(0) |> absolute()
        _ -> []
      end

    requests =
      for {value, sources} <- urls,
          {namespace, path, base_sources} <- address(value, bases) do
        %{
          http_method: http,
          namespace: namespace,
          path: path,
          resolved_from: from("address", sources) ++ from("namespace", base_sources)
        }
      end

    Enum.uniq_by(requests, &{&1.namespace, &1.path, &1.http_method}) ++ problems
  end

  defp candidates(text, values, class) do
    case ConfigValues.resolve(values, text) do
      {:ok, candidates} -> {Enum.map(candidates, &{&1.value, &1.sources}), []}
      {:error, reason} -> {[{text, []}], [{class, text, reason}]}
    end
  end

  defp absolute(candidates) do
    for {value, sources} <- candidates, {:ok, url} <- [ConfigValue.url(value)], do: {url, sources}
  end

  defp address(value, bases) do
    case ConfigValue.url(value) do
      {:ok, url} ->
        [{url.host, Web.join(url.path, ""), []}]

      :error ->
        relative(strip(value), bases)
    end
  end

  defp relative(path, []), do: [{nil, Web.join("", path), []}]

  defp relative(path, bases),
    do: for({url, sources} <- bases, do: {url.host, Web.join(url.path, path), sources})

  defp strip(path), do: path |> String.split(["?", "#"], parts: 2) |> hd()

  defp from(part, sources) do
    for s <- sources,
        do: %{"part" => part, "key" => s.key, "file" => s.file, "profile" => s.profile}
  end
end
