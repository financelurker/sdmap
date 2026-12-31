# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.HttpClients do
  @moduledoc """
  HTTP requests that an artifact makes through Spring's HTTP clients.

    * **HTTP interfaces** (`@HttpExchange`): an interface annotated
      `@HttpExchange` whose methods are annotated `@GetExchange`,
      `@PostExchange`, `@PutExchange`, `@DeleteExchange`,
      `@PatchExchange` or `@HttpExchange` (with `method`). The path is
      the interface's path (`value`) and the method's, joined; the
      interface's `url`, if it is an absolute URL (after placeholders are
      resolved), gives the namespace and a path prefix; else the base URL of
      the client does with which the code creates it (`createClient(X.class)`).
      These requests are read from the annotations and are exact.
    * **`RestTemplate`** (`getForObject`, `postForEntity`, `exchange` with
      an `HttpMethod` constant or a `RequestEntity`, …), **`RestClient`** and **`WebClient`**
      (`get()`, `post()`, `method(HttpMethod.X)`, then `uri(…)`): found
      in the bytecode with `SdmapJavaArchive.ClassFile.call_sites/2`. The
      URL is what `SdmapJavaArchive.Addresses` reads of how the code
      assembles it: constants, concatenation, `String.format`,
      `UriComponentsBuilder`, also in a lambda (`uri(b -> b.path("/a").build())`);
      a value the code computes at run time
      becomes `{}`. A field stands for its `@Value` expression, or that of
      the constructor parameter stored in it, and a field or getter of a
      `@ConfigurationProperties` class for its key (`SdmapSpring.CodeValues`). A URL that
      comes from a branch, another method, a field or a collection is
      followed there (`SdmapJavaFlow.Texts`), one request per way. A URL without any constant part (such as one only passed
      in from outside) gives no request but an `unresolved_url` problem.

  A relative URL is joined to the class's base URL: the string passed to
  `RestClient.builder().baseUrl(…)`, `RestClient.create(…)`,
  `WebClient.builder().baseUrl(…)`, `WebClient.create(…)` or
  `RestTemplateBuilder.rootUri(…)` in the same class, or, if the
  code does not tell it, the one `@Value` expression of the class (on a field or a
  parameter) that resolves to a URL. A class without base URL uses the
  artifact's, if the artifact has exactly one. What is joined to a base URL that the
  class does not pass itself is a guess (`heuristic`). The namespace of a request
  is the host of its URL, so that a request to `http://shop/…` meets the
  operations of the application named `shop`.

  `SdmapSpringConfig.Http` resolves the URLs, one request per distinct value
  over the profiles.
  """

  alias SdmapJavaArchive.{Addresses, ClassFile, Requests}
  alias SdmapSpring.{CodeValues, EntityManager, Java}
  alias SdmapSpringConfig.Http
  alias SdmapSpringConfig.Values, as: ConfigValues

  @rest_client "org.springframework.web.client.RestClient"
  @web_client "org.springframework.web.reactive.function.client.WebClient"
  @rest_template "org.springframework.web.client.RestTemplate"
  @rest_operations "org.springframework.web.client.RestOperations"
  @template_builder "org.springframework.boot.web.client.RestTemplateBuilder"
  @exchange "org.springframework.web.service.annotation."
  @proxies {"org.springframework.web.service.invoker.HttpServiceProxyFactory", "createClient"}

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
    "org/springframework/boot/web/client/RestTemplateBuilder",
    "org/springframework/web/service/invoker/HttpServiceProxyFactory"
  ]

  @typedoc """
  A request: HTTP method, namespace (or `nil`), path (with the base
  URL's path), the requesting method, whether it was found by a
  heuristic, and the configuration values used (`part`, `key`, `file`,
  `profile`). A request found in the code also has the `receiver`: the
  client it is made on, as `SdmapJavaArchive.Addresses` reads it (such as
  `[{:field, member}]` for a field of the class), or `nil`, and the
  `class` that makes the call: `method` is the one that decides the URL,
  which may be a caller (`SdmapJavaFlow.Texts.placed/3`).
  """
  @type request :: %{
          required(:http_method) => String.t(),
          required(:namespace) => String.t() | nil,
          required(:path) => String.t(),
          required(:method) => SdmapSdk.Element.t(),
          required(:heuristic) => boolean(),
          required(:resolved_from) => [map()],
          optional(:class) => SdmapSdk.Element.t(),
          optional(:receiver) => SdmapJavaArchive.Addresses.value() | nil
        }

  @typedoc "Reads the class file of a class: its bytes, or why not."
  @type read :: (SdmapSdk.Element.t() -> {:ok, binary()} | {:error, term()})

  @typedoc """
  A request whose URL has no constant part: the requesting method and the
  line of the call, if known.
  """
  @type unresolved :: %{method: SdmapSdk.Element.t(), line: pos_integer() | nil}

  @doc """
  The requests of the HTTP clients among `classes`, the placeholders
  that could not be resolved, each with the class it is in, and the
  requests whose URL has no constant part. `injected` are the beans in the
  fields (`SdmapJavaFlow.Injection.in_fields/2`).
  """
  @spec requests(
          Java.t(),
          [SdmapSdk.Element.t()],
          read(),
          ConfigValues.t(),
          SdmapJavaFlow.Classes.in_fields()
        ) ::
          {[request()], [{SdmapSdk.Element.t(), String.t(), term()}], [unresolved()]}
  def requests(java, classes, read, values, injected \\ %{}) do
    parsed =
      for class <- classes,
          {:ok, bytes} <- [read.(class)],
          :binary.match(bytes, @markers) != :nomatch,
          {:ok, c} <- [ClassFile.parse(bytes, addresses: url_targets())],
          do: {class, c}

    context = CodeValues.context(java, read, injected)

    bases =
      Map.new(parsed, fn {class, c} -> {class.id, base_texts(context, class, c.methods)} end)

    shared = shared_base(bases)

    of_class =
      for {class, _c} <- parsed, into: %{} do
        own = bases[class.id]
        {class.id, {class, if(own == [], do: shared, else: own)}}
      end

    calls = Enum.flat_map(parsed, fn {class, c} -> class_calls(context, class, c) end)

    read = fn {http, class, _receiver, begun?}, value ->
      {class, bases} = of_class[class]
      {method, url} = Requests.read(value)
      url = if begun?, do: after_base(url), else: url
      url_requests(method || http, url_text(context, url), bases, values, class)
    end

    code =
      for {{_http, class, receiver, _begun?}, place, at, result} <-
            CodeValues.placed(context, calls, read),
          {class, _bases} = of_class[class],
          do: request(result, place, at, class, receiver)

    exchanged = exchange_requests(java, classes, proxy_bases(context, parsed, of_class), values)
    {unresolved, code} = Enum.split_with(code, &match?({:unresolved_url, _}, &1))
    {requests, problems} = Enum.split_with(code ++ exchanged, &is_map/1)
    {requests, problems, Enum.uniq(for({_, u} <- unresolved, do: u))}
  end

  # The one base URL of the artifact, as a guess for a class without its own.
  defp shared_base(bases) do
    case for({_, own} <- bases, {text, _sure?} <- own, uniq: true, do: {text, false}) do
      [_] = one -> one
      _ -> []
    end
  end

  @base_urls [
    {@rest_client <> "$Builder", "baseUrl"},
    {@rest_client, "create"},
    {@web_client <> "$Builder", "baseUrl"},
    {@web_client, "create"},
    {@template_builder, "rootUri"}
  ]

  # The methods whose first argument is a URL, and the verbs of the fluent
  # clients, whose receiver is the client.
  defp url_targets do
    for(
      owner <- [@rest_template, @rest_operations],
      name <- Map.keys(@template_methods),
      do: {owner, name}
    ) ++
      for(
        owner <- [@rest_client, @web_client],
        spec <- @uri_specs,
        do: {owner <> "$" <> spec, "uri"}
      ) ++
      for(owner <- [@rest_client, @web_client], v <- @fluent_verbs, do: {owner, v}) ++
      @base_urls
  end

  ## Bytecode

  # The base URL that a class gives its clients, and whether the code passes it itself.
  defp base_texts(%{java: java} = context, class, methods) do
    elements = Map.new(Java.methods(java, class), &{&1.key, &1})

    texts =
      for m <- methods,
          site <- ClassFile.call_sites(m, @base_urls),
          element = elements["#{class.key}##{m.name}#{m.descriptor}"],
          text <- base_text(context, class, element, m, site),
          do: text

    case Enum.uniq_by(texts, &elem(&1, 0)) do
      [{text, _}] -> [{text, {text, true} in texts}]
      _ -> []
    end
  end

  defp base_text(_context, _class, _element, _m, %{strings: [text | _]}), do: [{text, true}]

  defp base_text(context, class, element, m, site) do
    passed = EntityManager.assembled(m, site)

    case element && passed && CodeValues.text(context, element, passed) do
      nil -> for text <- Java.value_expressions(context.java, class), do: {text, false}
      text -> [{text, true}]
    end
  end

  # The calls that take a URL, by verb, class and client.
  defp class_calls(context, class, parsed) do
    methods = Map.new(Java.methods(context.java, class), &{&1.key, &1})

    for m <- parsed.methods,
        element = methods["#{class.key}##{m.name}#{m.descriptor}"],
        element != nil,
        {http, site, on} <- template_calls(m) ++ fluent_calls(m),
        value = context |> CodeValues.followed(element, m) |> EntityManager.assembled(site),
        value != nil do
      # A lambda gets the builder of the client, which begins with the base URL.
      begun? = match?({_, _, "(Ljava/util/function/Function;)" <> _}, site.call)
      value = if begun?, do: [{:called, value}], else: value

      {{http, class.id, receiver(m, on), begun?},
       {element, Java.call_place(element, site), value}}
    end
  end

  defp after_base([:unknown | path]), do: path
  defp after_base(url), do: url

  # The client a call is made on: the receiver of the call itself, or of
  # the verb before `uri`.
  defp receiver(m, site) do
    Enum.find_value(m.addresses, fn a ->
      if a.call == site.call and a.occurrence == site.occurrence, do: a.receiver
    end)
  end

  # A request belongs to the method that decides its URL; its client is
  # found in the class that makes the call.
  defp request(%{} = request, method, at, class, receiver) do
    Map.merge(request, %{
      method: method,
      at: at,
      class: class,
      receiver: receiver
    })
  end

  defp request(:unresolved, method, at, _class, _receiver),
    do: {:unresolved_url, %{method: method, line: elem(at, 0)}}

  defp request(problem, _method, _at, _class, _receiver), do: problem

  # The requests to what the code assembles as the first argument of a
  # call; :unresolved for one without a constant part.
  defp url_requests(_http, :unresolved, _bases, _values, _class), do: [:unresolved]

  defp url_requests(http, url, bases, values, class) do
    # Those of a guessed base URL are a guess, unless they do not need it.
    sure =
      if match?([{_, false}], bases),
        do: resolve(http, url, [], values, class),
        else: :all

    for found <- resolve(http, url, for({text, _} <- bases, do: text), values, class) do
      with %{} <- found, do: Map.put(found, :heuristic, sure != :all and found not in sure)
    end
  end

  defp url_text(context, value) do
    if Addresses.anchored?(value),
      do: Addresses.render(value, &CodeValues.field_text(context, &1)),
      else: :unresolved
  end

  defp template_calls(m) do
    targets =
      for owner <- [@rest_template, @rest_operations],
          name <- Map.keys(@template_methods),
          do: {owner, name}

    for %{call: {_, name, _}} = site <- ClassFile.call_sites(m, targets),
        do: {Map.fetch!(@template_methods, name) || field_method(site.fields), site, site}
  end

  # `client.get().uri("…")`: each `uri` call with the HTTP method of the
  # verb before it, and that verb's call.
  defp fluent_calls(m) do
    verbs = for owner <- [@rest_client, @web_client], v <- @fluent_verbs, do: {owner, v}

    uris =
      for owner <- [@rest_client, @web_client],
          spec <- @uri_specs,
          do: {owner <> "$" <> spec, "uri"}

    m
    |> ClassFile.call_sites(verbs ++ uris)
    |> Enum.reduce({nil, []}, fn
      %{call: {_, "uri", _}} = site, {{http, verb}, acc} ->
        {nil, [{http, site, verb} | acc]}

      %{call: {_, "uri", _}}, {nil, acc} ->
        {nil, acc}

      %{call: {_, "method", _}} = site, {_, acc} ->
        {{field_method(site.fields), site}, acc}

      %{call: {_, verb, _}} = site, {_, acc} ->
        {{String.upcase(verb), site}, acc}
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

  defp exchange_requests(java, classes, proxies, values) do
    for class <- classes,
        [exchange | _] <- [Java.find(java, Java.annotations(class), @exchange <> "HttpExchange")],
        prefix = Java.string(exchange, "value") || "",
        bases = exchange_bases(Java.string(exchange, "url"), proxies[class.key]),
        m <- Java.methods(java, class),
        {http, path} <- exchange_methods(java, m),
        base <- bases,
        result <- resolve(http, Http.join(prefix, path), List.wrap(base), values, class) do
      with %{} = r <- result, do: Map.merge(r, %{method: m, heuristic: false})
    end
  end

  defp exchange_bases(nil, proxies), do: proxies || [nil]
  defp exchange_bases(own, _proxies), do: [own]

  # The base URLs of the clients with which the code creates each HTTP interface:
  # of the method that does it, else of its class; `nil` if it is not known.
  defp proxy_bases(context, parsed, of_class) do
    for {class, c} <- parsed,
        m <- c.methods,
        %{classes: [_ | _] = made} <- ClassFile.call_sites(m, [@proxies]),
        reduce: %{} do
      bases ->
        own = base_texts(context, class, [m])
        own = if own == [], do: elem(of_class[class.id], 1), else: own
        base = with {text, _sure?} <- List.first(own), do: text
        Map.update(bases, List.last(made), [base], &Enum.uniq(Enum.sort([base | &1])))
    end
  end

  defp exchange_methods(java, method) do
    for {name, http} <- Enum.sort(@exchange_methods),
        a <- Java.find(java, Java.annotations(method), @exchange <> name),
        http = http || Java.string(a, "method"),
        http != nil,
        do: {String.upcase(http), Java.string(a, "value") || Java.string(a, "url") || ""}
  end

  # The requests, and each problem with the class that it is in.
  defp resolve(http, url, bases, values, class) do
    for found <- Http.requests(http, url, bases, values) do
      with {text, reason} <- found, do: {class, text, reason}
    end
  end
end
