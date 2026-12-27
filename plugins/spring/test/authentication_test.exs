# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.AuthenticationTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSdk.Element
  alias SdmapSpec.Contract
  alias SdmapSpring.Analyzer

  @s "io.sdmap.secure."
  @security "org.springframework.security."
  @authenticate "authenticate(L" <>
                  "org/springframework/security/core/Authentication;)" <>
                  "Lorg/springframework/security/core/Authentication;"
  @manager @security <> "authentication.AuthenticationManager#" <> @authenticate
  @details @security <> "core.userdetails.UserDetailsService"
  @load "loadUserByUsername(Ljava/lang/String;)" <>
          "Lorg/springframework/security/core/userdetails/UserDetails;"

  defp class(elements, name),
    do: Enum.find(elements, &(&1.type == "unit" and &1.key == @s <> name))

  # `elements` with a method `signature` in the class `name` that makes
  # `calls` (keys of methods) on line 7, and the operation it exposes.
  defp with_method(elements, name, signature, calls \\ []) do
    class = class(elements, name)
    key = class.key <> "#" <> signature
    nodes = for call <- calls, do: %{"kind" => "call", "line" => 7, "method" => call}

    method =
      Element.new("function", class.source, key,
        parent: class.id,
        layers: ["java"],
        attributes: %{
          "kind" => "method",
          "access" => ["public"],
          "annotations" => [],
          "control_flow" => %{"nodes" => nodes, "edges" => []}
        }
      )

    api =
      Element.new("operation", class.source, Contract.key("java", nil, key),
        attributes: %{"contract" => Contract.attribute("call", "java", nil, key)}
      )

    [method, api | elements]
  end

  defp change(elements, name, attribute, value) do
    key = @s <> name

    Enum.map(elements, fn
      %{type: "unit", key: ^key} = e -> put_in(e.attributes[attribute], value)
      e -> e
    end)
  end

  # What the method `login()V` of the public controller requests, as the
  # address of each operation with the link's attributes.
  defp requested(elements) do
    {:ok, c} = Analyzer.analyze(security_app(elements))
    by_id = Map.new(elements, &{&1.id, &1})
    login = Enum.find(elements, &(&1.key == @s <> "web.PublicController#login()V"))

    for l <- c.links, l.type == "requests", l.from == login.id do
      {by_id[l.to].attributes["contract"]["address"], l.attributes}
    end
  end

  # The security app with a login that asks Spring Security through
  # `asking`, and the page controller as a bean of the type `interface`
  # with the method `signature`.
  defp app(asking, interface \\ @details, signature \\ @load) do
    security_app_elements()
    |> with_method("web.PublicController", "login()V", [asking])
    |> change("web.PageController", "interfaces", [interface])
    |> with_method("web.PageController", signature)
  end

  test "a method that lets Spring Security authenticate requests the bean that loads the user" do
    assert requested(app(@manager)) == [
             {@s <> "web.PageController#" <> @load,
              %{"heuristic" => true, "lines" => [7], "nodes" => [0]}}
           ]
  end

  test "it requests an AuthenticationProvider bean, through a provider or a ProviderManager too" do
    provider = @security <> "authentication.AuthenticationProvider"

    for type <- ~w(AuthenticationManager AuthenticationProvider ProviderManager) do
      asking = @security <> "authentication." <> type <> "#" <> @authenticate

      assert [{address, %{"heuristic" => true}}] = requested(app(asking, provider, @authenticate))
      assert address == @s <> "web.PageController#" <> @authenticate
    end
  end

  test "a bean inherits the method from its super class in the map" do
    elements =
      security_app_elements()
      |> with_method("web.PublicController", "login()V", [@manager])
      |> change("api.OrderApi", "interfaces", [@details])
      |> with_method("api.OrderApi", @load)
      |> change("web.PageController", "super", @s <> "api.OrderApi")

    # The page controller and the class above it are both beans: one link.
    assert [{inherited, _}] = requested(elements)
    assert inherited == @s <> "api.OrderApi#" <> @load

    # Only the class below is a bean of that type.
    below = change(elements, "api.OrderApi", "annotations", [])
    assert [{^inherited, _}] = requested(below)
  end

  test "beans of one type with several such methods are not requested" do
    elements =
      app(@manager)
      |> change("api.OrderApi", "interfaces", [@details])
      |> with_method("api.OrderApi", @load)

    assert requested(elements) == []
  end

  test "nothing is requested without such a bean or such a call" do
    no_bean =
      security_app_elements()
      |> with_method("web.PublicController", "login()V", [@manager])
      |> with_method("web.PageController", @load)

    assert requested(no_bean) == []

    other = @security <> "authentication.AuthenticationManager#toString()Ljava/lang/String;"
    assert requested(app(other)) == []

    # A class that is no bean.
    plain = change(app(@manager), "web.PageController", "annotations", [])
    assert requested(plain) == []
  end

  test "a method that calls the bean's method itself gets no link for it" do
    elements = app(@manager)
    login = Enum.find(elements, &(&1.key == @s <> "web.PublicController#login()V"))
    load = Enum.find(elements, &(&1.key == @s <> "web.PageController#" <> @load))
    input = security_app(elements)
    direct = SdmapSdk.Link.new("calls", login.id, load.id, %{"order" => 0})

    {:ok, c} = Analyzer.analyze(%{input | links: [direct | input.links]})
    assert [] == for(l <- c.links, l.type == "requests", l.from == login.id, do: l)
  end
end
