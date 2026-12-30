# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.RequestsTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.{Requests, TextFlow}

  doctest SdmapJavaArchive.Requests

  @uri "Ljava/net/URI;"
  @builder "java.net.http.HttpRequest$Builder"
  @body "Ljava/net/http/HttpRequest$BodyPublisher;"
  @build {:invoke, {@builder, "build", "()Ljava/net/http/HttpRequest;"}, :interface}
  @spring "org.springframework.web.util.UriBuilder"

  # What the code passes to `use`.
  defp used(code, descriptor) do
    code = code ++ [{:invoke, {"a.B", "use", "(Ljava/lang/Object;)V"}, :static}]
    code = Enum.with_index(code, &{&2, &1})
    [value] = List.last(TextFlow.scan(code, descriptor, true).calls).arguments
    value
  end

  defp builder(name, arguments),
    do:
      {:invoke, {@builder, name, "(#{arguments})Ljava/net/http/HttpRequest$Builder;"}, :interface}

  defp uri(name, arguments),
    do:
      {:invoke, {@spring, name, "(#{arguments})Lorg/springframework/web/util/UriBuilder;"},
       :interface}

  test "the last URL and the last method count" do
    code = [
      {:invoke,
       {"java.net.http.HttpRequest", "newBuilder",
        "(#{@uri})Ljava/net/http/HttpRequest$Builder;"}, :static},
      builder("DELETE", ""),
      :push,
      builder("PUT", @body),
      {:load, 1},
      builder("uri", @uri),
      @build
    ]

    assert [{:load, 0} | code] |> used("(#{@uri}#{@uri})V") |> Requests.read() ==
             {"PUT", [{:parameter, 1}]}
  end

  test "a request that another method began has the method that is set here" do
    code = [{:load, 0}, builder("DELETE", ""), @build]
    assert code |> used("(L#{@builder};)V") |> Requests.read() == {"DELETE", [{:parameter, 0}]}
    # What it was begun with may be anything.
    code = [{:load, 0}, {:load, 1}, builder("uri", @uri), @build]
    assert {"ANY", _} = code |> used("(L#{@builder};#{@uri})V") |> Requests.read()
  end

  test "the builder of a client begins with its base URL, or with the host that is set" do
    path = [{:string, "/a"}, uri("path", "Ljava/lang/String;")]
    host = [{:string, "shop"}, uri("host", "Ljava/lang/String;")]
    build = {:invoke, {@spring, "build", "([Ljava/lang/Object;)#{@uri}"}, :interface}
    used = &used([{:load, 0} | &1] ++ [:push, build], "(L#{@spring};)V")

    assert used.(path) == [{:parameter, 0}, {:text, "/a"}]
    assert used.(host ++ path) == [{:text, "http://shop/a"}]
    assert used.(path ++ host) == [{:text, "http://shop/a"}]
  end
end
