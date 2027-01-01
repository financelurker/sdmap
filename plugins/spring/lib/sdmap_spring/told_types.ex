# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.ToldTypes do
  @moduledoc """
  The type arguments that an event tells Spring at run time, because its
  class implements `ResolvableTypeProvider`:

      class Created<T> implements ResolvableTypeProvider {
        Created(T what) { this.what = what; }
        ResolvableType getResolvableType() {
          return ResolvableType.forClassWithGenerics(getClass(), ResolvableType.forInstance(what));
        }
      }

  `publishEvent(new Created<>(order))` publishes a `Created<Order>`. The code
  of `getResolvableType` names the fields whose classes it tells, the
  constructors show which of their parameters these fields hold, and
  `SdmapJavaFlow` which objects they get. If one of these is not known, neither are
  the type arguments.
  """

  alias SdmapSdk.Element
  alias SdmapSpring.Java

  @type_of "org.springframework.core.ResolvableType#"
  @provider "getResolvableType()Lorg/springframework/core/ResolvableType;"
  @class_of "java.lang.Object#getClass()Ljava/lang/Class;"
  @this %{"this" => true}

  # Classes of the Java platform that have no class below them.
  @final ~w(java.lang.String java.lang.Integer java.lang.Long java.lang.Boolean
            java.lang.Double java.util.UUID)

  @doc """
  The class of an event that `method` creates and passes at the node `at`, with the type
  arguments that it tells (`app.Created<app.Order>`), or without them.
  """
  @spec event(SdmapJavaFlow.context(), String.t(), Element.t(), non_neg_integer() | nil) ::
          String.t()
  def event(%{java: java} = flow, class, method, at) do
    with %{attributes: %{"type_parameters" => [_ | _]}} = type <- java.types[class],
         [_ | _] = fields <- told(java, type),
         [made] <- created(method, at, class),
         arguments = for(f <- fields, do: argument(flow, method, made, f)),
         true <- Enum.all?(arguments) do
      "#{class}<#{Enum.join(arguments, ", ")}>"
    else
      _ -> class
    end
  end

  # The fields whose classes `getResolvableType` gives as the type arguments of the class.
  defp told(java, type) do
    provider =
      Enum.find_value(Java.hierarchy(java, type), &Java.method(java, "#{&1.key}##{@provider}"))

    nodes = nodes(provider)

    with [%{"node" => n}] <- for(%{"kind" => "return", "value" => v} <- nodes, do: v),
         %{"method" => @type_of <> "forClassWithGenerics(" <> _, "from" => [own, given]} <-
           Enum.at(nodes, n),
         %{"method" => @class_of, "on" => @this} <- node(nodes, own),
         %{"computed" => given} <- given,
         fields = Enum.map(given, &field(node(nodes, &1))),
         true <- Enum.all?(fields),
         do: fields,
         else: (_ -> [])
  end

  defp field(%{"method" => @class_of, "on" => %{"field" => name, "of" => @this}}), do: name

  defp field(%{
         "method" => @type_of <> "forInstance(" <> _,
         "from" => [%{"field" => name, "of" => @this}]
       }),
       do: name

  defp field(_node), do: nil

  # The one object of the class that the call at `at` gets directly.
  defp created(method, at, class) do
    nodes = nodes(method)

    for %{"node" => n} <- (is_integer(at) && Enum.at(nodes, at)["from"]) || [],
        %{"kind" => "create", "class" => ^class} = made <- [Enum.at(nodes, n)],
        uniq: true,
        do: Map.put(made, "at", n)
  end

  # The class of the object that the constructor puts into the field.
  defp argument(flow, method, made, field) do
    with i when is_integer(i) <- parameter(flow.java, made["method"], field, 8),
         [_ | _] = sites <- SdmapJavaFlow.sites(flow, method, made, i),
         [class] <- sites |> Enum.map(&class(flow, &1)) |> Enum.uniq(),
         do: class,
         else: (_ -> nil)
  end

  defp class(_flow, %{class: class}) when is_binary(class), do: class

  # A declared type is the class of the object if there is none below it.
  defp class(flow, site) do
    type = List.first(site[:declared] || [])

    cond do
      type in @final -> type
      flow.below[type] == [type] -> type
      true -> nil
    end
  end

  # The parameter of a constructor that ends up in a field, also by way of the constructor
  # above that it calls.
  defp parameter(java, key, field, steps) when steps > 0 do
    Enum.find_value(nodes(Java.method(java, key)), fn
      %{"kind" => "write", "field" => ^field, "of" => @this, "value" => %{"parameter" => i}} ->
        i

      %{"constructor" => true, "method" => above, "from" => [_ | _] = given} ->
        with i when is_integer(i) <- parameter(java, above, field, steps - 1),
             %{"parameter" => i} <- Enum.at(given, i),
             do: i,
             else: (_ -> nil)

      _ ->
        nil
    end)
  end

  defp parameter(_java, _key, _field, _steps), do: nil

  defp node(nodes, %{"node" => n}), do: Enum.at(nodes, n)
  defp node(_nodes, _origin), do: nil

  defp nodes(%Element{attributes: %{"control_flow" => %{"nodes" => nodes}}}), do: nodes
  defp nodes(_method), do: []
end
