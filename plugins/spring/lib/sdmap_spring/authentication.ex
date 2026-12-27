# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Authentication do
  @moduledoc """
  The code of the application that Spring Security calls when the
  application authenticates someone itself.

  A method that calls `authenticate` of an `AuthenticationManager` (or of
  an `AuthenticationProvider` or a `ProviderManager`) runs code that its
  bytecode does not name: Spring Security asks the beans of the
  application. Such a method `requests`

    * `loadUserByUsername` of the bean that is a `UserDetailsService`, and
    * `authenticate` of the bean that is an `AuthenticationProvider`,

  the bean's own method or the nearest of a super class in the map. The
  link leads to the `operation` that this method `exposes` as part of the
  API of its artifact (technology `java`), which the `jar` analyzer
  records for every public method, so readers go on from the call into
  the bean's code. Its `lines` are those of the calls of `authenticate`.

  Whether Spring Security is set up to ask a bean is not read, so the
  links are `heuristic`. If the beans of a type have several such methods
  between them, none is linked: Spring Security takes a bean on its own
  only if it is the only one of its type, and which one an application
  hands over otherwise is not read. A bean of another `jar` source of the
  map counts too. A method that calls the bean's method itself gets no
  such link, and neither does that method for a call of its own.

  An application that lets Spring Security authenticate on its own (form
  login, HTTP Basic) calls no `authenticate`, so its beans get no link.
  """

  alias SdmapSdk.{Element, Link}
  alias SdmapSpring.{Events, Java, Proxied}

  @authenticate "authenticate(Lorg/springframework/security/core/Authentication;)" <>
                  "Lorg/springframework/security/core/Authentication;"

  # The methods of Spring Security that ask the beans, by their keys.
  @asking (for type <- ~w(AuthenticationManager AuthenticationProvider ProviderManager) do
             "org.springframework.security.authentication." <> type <> "#" <> @authenticate
           end)

  # The method of each interface that Spring Security calls on a bean.
  @asked %{
    "org.springframework.security.authentication.AuthenticationProvider" => @authenticate,
    "org.springframework.security.core.userdetails.UserDetailsService" =>
      "loadUserByUsername(Ljava/lang/String;)" <>
        "Lorg/springframework/security/core/userdetails/UserDetails;"
  }

  @doc """
  The `requests` links of the methods of `classes`, with `elements` and
  `links` those of the map so far.
  """
  @spec links(Java.t(), [Element.t()], [Element.t()], [Link.t()]) :: [Link.t()]
  def links(java, classes, elements, links) do
    case for(c <- classes, m <- Java.methods(java, c), k = asking(m), k != nil, do: {m, k}) do
      [] ->
        []

      callers ->
        called = for %{type: "calls"} = l <- links, into: MapSet.new(), do: {l.from, l.to}
        asked = asked(java, elements)

        for {method, through} <- callers,
            {target, operation} <- asked,
            target.id != method.id and not MapSet.member?(called, {method.id, target.id}) do
          [owner, _signature] = String.split(through, "#", parts: 2)
          places = Java.call_places(method, {owner, "authenticate"})

          Link.new(
            "requests",
            method.id,
            operation.id,
            Link.put_places(%{"heuristic" => true}, places)
          )
        end
    end
  end

  # The key of the method of Spring Security that `method` calls: of
  # several, the first by key.
  defp asking(%Element{attributes: %{"control_flow" => %{"nodes" => nodes}}})
       when is_list(nodes) do
    for(%{"kind" => "call", "method" => key} when key in @asking <- nodes, do: key)
    |> Enum.min(fn -> nil end)
  end

  defp asking(_method), do: nil

  # The method that Spring Security calls on the beans of each asked type,
  # with the operation it exposes as part of the API of its artifact
  # (technology `java`), sorted by key; none for a type whose beans have
  # several such methods.
  defp asked(java, elements) do
    api =
      for %Element{type: "operation", attributes: %{"contract" => %{"technology" => "java"}}} = e <-
            elements,
          into: %{},
          do: {{e.source, e.attributes["contract"]["address"]}, e}

    beans = Proxied.find(java, Java.classes(java) ++ java.others)

    for class <- Proxied.classes(beans),
        type <- Events.super_types(java, class.key),
        signature = @asked[type],
        signature != nil,
        method = Enum.find(declared(java, class), &(Java.signature(&1) == signature)),
        method != nil,
        uniq: true do
      {type, method}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn
      {_type, [method]} -> for o <- List.wrap(api[{method.source, method.key}]), do: {method, o}
      {_type, _several} -> []
    end)
    |> Enum.sort_by(fn {method, _operation} -> method.key end)
  end

  defp declared(java, class),
    do: for(c <- Java.super_classes(java, class), m <- Java.methods(java, c), do: m)
end
