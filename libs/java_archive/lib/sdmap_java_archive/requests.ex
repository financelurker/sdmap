# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Requests do
  @moduledoc """
  HTTP requests that code assembles call by call, as values of
  `SdmapJavaArchive.Addresses`.

      HttpRequest.newBuilder(uri).POST(body).build()      // POST uri
      RequestEntity.get(uri).accept(json).build()         // GET uri
      connection.setRequestMethod("PUT")                  // PUT the URL it was opened for

  A request is the value of what each call sets, one after the other, each behind
  a mark that says what it is. So a request keeps its form also where another
  method begins it or adds to it, and `read/1` takes the last URL and the last
  method, as the libraries do. An object is changed by the calls on it, whether
  the code goes on with what they return or not.
  """

  alias SdmapJavaArchive.Addresses

  @request "java.net.http.HttpRequest"
  @builder @request <> "$Builder"
  @connections ~w(java.net.URLConnection java.net.HttpURLConnection
                  javax.net.ssl.HttpsURLConnection)
  @entity "org.springframework.http.RequestEntity"
  @entity_builders [@entity <> "$HeadersBuilder", @entity <> "$BodyBuilder"]
  @http_method "org.springframework.http.HttpMethod"
  @methods ~w(GET HEAD POST PUT PATCH DELETE OPTIONS TRACE)
  @verbs Enum.map(@methods, &String.downcase/1)
  @marks for what <- ~w(url method body), do: "\0" <> what <> "\0"

  @classes [@request, @builder, @entity, "java.net.URL"] ++ @connections ++ @entity_builders

  @doc "The classes whose calls `call/3` knows."
  defguard is_request(class) when class in @classes

  @doc """
  What a call gives, from the value of the object it is made on and those of its
  arguments: a new object (`:new`), or that object, which now has another value
  (`:changed`). `nil` if it is no such call.
  """
  @spec call(Addresses.member(), Addresses.value() | nil, [Addresses.value()]) ::
          {:new | :changed, Addresses.value()} | nil
  def call({@request, "newBuilder", "()" <> _}, nil, []), do: {:new, []}
  def call({@request, "newBuilder", "(Ljava/net/URI;" <> _}, nil, [uri]), do: {:new, url(uri)}
  def call({@request, "newBuilder", _}, nil, [request, _filter]), do: {:new, request}
  def call({@builder, name, _}, on, _args) when name in ~w(build copy), do: {:new, on}
  def call({@builder, "uri", _}, on, [uri]), do: set(on, url(uri))
  def call({@builder, "method", _}, on, [method, _body]), do: set(on, method(method))
  def call({@builder, name, _}, on, _args) when name in @methods, do: set(on, method(name))
  def call({@builder, _name, _}, on, _args), do: {:changed, on}

  def call({"java.net.URL", "openConnection", _}, on, _args), do: {:new, url(on)}

  def call({class, "setRequestMethod", _}, on, [method]) when class in @connections,
    do: set(on, method(method))

  def call({class, "getOutputStream", _}, on, []) when class in @connections,
    do: set(on, mark("body"))

  def call({@entity, name, _}, nil, [uri | _]) when name in @verbs,
    do: {:new, Addresses.join(url(uri), method(String.upcase(name)))}

  def call({@entity, "method", _}, nil, [method, uri | _]),
    do: {:new, Addresses.join(url(uri), method(method))}

  def call({class, name, _}, on, _args)
      when class in @entity_builders and name in ~w(build body),
      do: {:new, on}

  def call({class, _name, _}, on, _args) when class in @entity_builders, do: {:changed, on}
  def call(_call, _on, _args), do: nil

  @doc "The value of a new `RequestEntity`, from the arguments with their types."
  @spec created([{String.t(), Addresses.value()}]) :: Addresses.value()
  def created(arguments) do
    Enum.reduce(arguments, [], fn
      {"java.net.URI", uri}, value -> Addresses.join(value, url(uri))
      {@http_method, method}, value -> Addresses.join(value, method(method))
      _other, value -> value
    end)
  end

  defp set(on, setting), do: {:changed, Addresses.join(on, setting)}

  defp url(value), do: Addresses.join(mark("url"), value)
  defp method(name) when is_binary(name), do: Addresses.join(mark("method"), [{:text, name}])
  defp method(value), do: Addresses.join(mark("method"), value)

  defp mark(what), do: [{:text, "\0" <> what <> "\0"}]

  @doc """
  The method and the URL of a request; `ANY` for a method that the code computes.
  A value that is no request is its own URL, without a method.

      iex> SdmapJavaArchive.Requests.read([{:text, "http://shop/orders"}])
      {nil, [{:text, "http://shop/orders"}]}
  """
  @spec read(Addresses.value()) :: {String.t() | nil, Addresses.value()}
  def read(value) do
    {_, found} =
      Enum.reduce(value, {:start, %{}}, fn
        {:text, text}, acc ->
          ~r/\0(?:url|method|body)\0/
          |> Regex.split(text, include_captures: true, trim: true)
          |> Enum.reduce(acc, &setting/2)

        part, acc ->
          part(part, acc)
      end)

    case found do
      %{"url" => url} -> {verb(found), url}
      %{"method" => _} -> {verb(found), Map.get(found, :start, [:unknown])}
      _ -> {nil, value}
    end
  end

  defp setting(mark, {_at, found}) when mark in @marks do
    at = String.trim(mark, "\0")
    {at, Map.put(found, at, [])}
  end

  defp setting(text, acc), do: part({:text, text}, acc)

  defp part(part, {at, found}),
    do: {at, Map.update(found, at, [part], &Addresses.join(&1, [part]))}

  # A connection that sends a body makes a POST of a GET.
  defp verb(%{"method" => [{:text, "GET"}], "body" => _}), do: "POST"
  defp verb(%{"method" => [{:text, name}]}) when name in @methods, do: name

  defp verb(%{"method" => [{:field, {@http_method, name, _}}]}) when name in @methods, do: name
  defp verb(%{"method" => _}), do: "ANY"
  # Of an object that the code gets, another method may be set.
  defp verb(%{start: [_ | _]}), do: "ANY"
  defp verb(%{"body" => _}), do: "POST"
  defp verb(_found), do: "GET"
end
