# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpringConfig.HttpTest do
  use ExUnit.Case, async: true

  alias SdmapSpringConfig.{Http, Values}

  doctest SdmapSpringConfig.Http

  defp requests(url, bases \\ []) do
    content = "shop.url=http://Shop:8080/v1\n"
    file = "application.properties"
    values = Values.read([%{path: file, entry: file, content: content}])

    for found <- Http.requests("GET", url, bases, values) do
      with %{namespace: namespace, path: path} <- found, do: {namespace, path}
    end
  end

  test "the host names the service, and the path is what follows it" do
    assert requests("${shop.url}/items/{}?q=1") == [{"shop", "/v1/items/{}"}]
    assert requests("/items", ["${shop.url}"]) == [{"shop", "/v1/items"}]
    assert requests("/items") == [{nil, "/items"}]
    assert requests("/items", ["http://a", "http://b"]) == [{nil, "/items"}]
  end

  test "the own machine names no service" do
    for host <- ~w(localhost LOCALHOST:8080 127.0.0.1:80 [::1]:8080),
        do: assert(requests("http://#{host}/items") == [{nil, "/items"}])
  end

  test "what the code computes of a host or port is not known" do
    assert requests("http://{}/items") == [{nil, "/items"}]
    assert requests("http://shop:{}/items") == [{"shop", "/items"}]
    assert requests("http://shop:8080{}/items") == [{"shop", "/{}/items"}]
    assert requests("http://localhost:8080{}") == [:unresolved]
  end

  test "a URL that is not one of HTTP is no request" do
    assert requests("file:/etc/hosts") == []
    assert requests("jar:file:/a.jar!/b") == []
  end

  test "a placeholder without a value stays, with the problem" do
    assert [{nil, "/${none}/items"}, {"${none}/items", _reason}] = requests("${none}/items")
  end
end
