# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.AnswersTest do
  use ExUnit.Case, async: true

  alias SdmapJar.Answers

  @entity "org.springframework.http.ResponseEntity"

  defp number(n), do: %{"constant" => "#{n}"}

  defp annotation(name), do: %{"type" => "org.springframework.web.bind.annotation.#{name}"}

  # The places marked, by default in a handler of Spring.
  defp marked(nodes, opts \\ []) do
    method = %{
      name: opts[:name] || "run",
      annotations: Enum.map(opts[:on] || ["GetMapping"], &annotation/1),
      control_flow: %{"nodes" => nodes, "edges" => []}
    }

    class = %{super: opts[:super] || "java.lang.Object", annotations: []}
    flow = Answers.mark(method, class, opts[:returns] || "void")
    for {%{"outcome" => "error"}, i} <- Enum.with_index(flow["nodes"]), do: i
  end

  # Whether a function answers with an error that returns what the last of the calls
  # gives, each on what the one before gave.
  defp error?(calls) do
    nodes =
      for {{key, from}, i} <- Enum.with_index(calls),
          do: %{
            "kind" => "call",
            "method" => key,
            "from" => from,
            "on" => i > 0 && %{"node" => i - 1}
          }

    marked(nodes ++ [%{"kind" => "return", "value" => %{"node" => length(calls) - 1}}]) == [
      length(calls)
    ]
  end

  test "a servlet that sets a status of 400 or above" do
    for package <- ~w(javax jakarta),
        class <- ~w(HttpServletResponse HttpServletResponseWrapper) do
      call = fn name, from ->
        %{
          "kind" => "call",
          "method" => "#{package}.servlet.http.#{class}##{name}",
          "from" => from
        }
      end

      assert marked([call.("sendError(I)V", [number(503)])]) == [0]
      assert marked([call.("setStatus(I)V", [number(404)])]) == [0]
      assert marked([call.("setStatus(I)V", [number(204)])]) == []
      assert marked([call.("setHeader(L;L;)V", [number(404)])]) == []
    end
  end

  test "`setStatus` counts only in a handler after which nothing sets the status again" do
    for package <- ~w(javax jakarta) do
      response = "#{package}.servlet.http.HttpServletResponse"
      servlet = "#{package}.servlet.http.HttpServlet"
      call = &%{"kind" => "call", "method" => "#{response}##{&1}(I)V", "from" => [number(404)]}
      places = &{marked([call.("setStatus")], &1), marked([call.("sendError")], &1)}

      assert places.(on: ["PostMapping"]) == {[0], [0]}
      assert places.(on: [], super: servlet, name: "doPost") == {[0], [0]}
      # Spring sets the status of the answer.
      assert places.(on: ["PostMapping", "ResponseStatus"]) == {[], [0]}
      assert places.(on: ["PostMapping"], returns: @entity) == {[], [0]}
      # A method that handlers call.
      assert places.(on: []) == {[], [0]}
      assert places.(on: [], super: servlet, name: "refuse") == {[], [0]}
    end
  end

  test "an answer of Spring that is made with an error" do
    build = {@entity <> "$HeadersBuilder#build()L;", nil}
    ok = %{"static" => "org.springframework.http.HttpStatus#OK"}
    conflict = %{"static" => "org.springframework.http.HttpStatus#CONFLICT"}
    code = {"org.springframework.http.HttpStatusCode#valueOf(I)L;", [number(422)]}

    assert error?([{@entity <> "#notFound()L;", nil}, build])
    assert error?([{@entity <> "#status(L;)L;", [conflict]}, build])
    assert error?([code, {@entity <> "#status(L;)L;", [%{"node" => 0}]}, build])
    assert error?([{@entity <> "#<init>(L;L;)V", [ok, conflict]}])
    refute error?([{@entity <> "#<init>(L;L;)V", [conflict, ok]}])
    refute error?([{@entity <> "#status(L;)L;", [ok]}, build])
    refute error?([{@entity <> "#ok(L;)L;", [conflict]}])
    refute error?([{"x.Client#ask()L;", nil}])
  end

  test "one of JAX-RS, whose builder may get another status" do
    for package <- ~w(javax jakarta) do
      response = "#{package}.ws.rs.core.Response"
      build = {response <> "$ResponseBuilder#build()L;", nil}
      static = fn name -> [%{"static" => response <> "$Status#" <> name}] end

      assert error?([{response <> "#status(L;)L;", static.("CONFLICT")}, build])
      assert error?([{response <> "#serverError()L;", nil}, build])
      refute error?([{response <> "#status(L;)L;", static.("ACCEPTED")}, build])
      refute error?([{response <> "#ok()L;", nil}, build])

      change = {response <> "$ResponseBuilder#status(I)L;", [number(404)]}
      assert error?([{response <> "#ok()L;", nil}, change, build])
    end
  end
end
