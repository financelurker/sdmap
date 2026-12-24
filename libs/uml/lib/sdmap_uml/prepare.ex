# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Prepare do
  @moduledoc """
  Calls that only prepare a message, which diagrams show as one step
  "Prepare <message>" instead of each call.

  A `data_type` element may name the `class` that the code uses for it and
  the `builder` that creates its objects, in the attribute of the language
  (as `grpc_java` writes it for a protobuf message, see the
  specification's gRPC technology). A call
  prepares the message if it is

    * a call of any method of the builder (`setName`, `addTags`,
      `putQuantities`, `build`, …), or
    * a call of `newBuilder` or `toBuilder` of the message's class.

  The step's result is the message once a call of `build` or
  `buildPartial` is among its calls, otherwise the builder: then the
  code hands the builder on (to a framework, say) instead of the message.

  Everything is a pure function of the elements: a message comes only
  from its `data_type` element, never from a class name alone.
  """

  @typedoc """
  The classes whose calls prepare a message: for each class key, the
  message's name and whether the class is the message's own class or
  its builder.
  """
  @type builders :: %{String.t() => {String.t(), :message | :builder}}

  @typedoc "A message prepared by a step: its name and whether the step builds it."
  @type prepared :: {String.t(), boolean()}

  # Methods of a message's class that start its builder.
  @starts ~w(newBuilder toBuilder)
  # Methods of a builder that build the message.
  @builds ~w(build buildPartial)

  @doc """
  The classes whose calls prepare a message, from the `data_type`
  elements among `elements`. If two data types name the same class, the
  one with the lowest id counts.

      iex> dt = %SdmapSdk.Element{id: "d", type: "data_type", key: "grpc a.Hello", name: "Hello",
      ...>   source: "s", attributes: %{"java" => %{"class" => "org.a.Hello", "builder" => "org.a.Hello$Builder"}}}
      iex> SdmapUml.Prepare.builders([dt])
      %{"org.a.Hello" => {"Hello", :message}, "org.a.Hello$Builder" => {"Hello", :builder}}
  """
  @spec builders([SdmapSdk.Element.t()]) :: builders()
  def builders(elements) do
    elements
    |> Enum.filter(&(&1.type == "data_type"))
    |> Enum.sort_by(& &1.id, :desc)
    |> Enum.reduce(%{}, fn element, acc ->
      for {_language, %{"class" => class, "builder" => builder}} <- element.attributes,
          is_binary(class) and is_binary(builder),
          reduce: acc do
        acc ->
          acc
          |> Map.put(class, {element.name, :message})
          |> Map.put(builder, {element.name, :builder})
      end
    end)
  end

  @doc """
  What a call of the method with key `key` (`<class>#<name>(<descriptor>)`)
  prepares, if anything: the message and whether the call builds it.

      iex> builders = %{"org.a.Hello" => {"Hello", :message}, "org.a.Hello$Builder" => {"Hello", :builder}}
      iex> SdmapUml.Prepare.step("org.a.Hello#newBuilder()Lorg/a/Hello$Builder;", builders)
      {"Hello", false}
      iex> SdmapUml.Prepare.step("org.a.Hello$Builder#build()Lorg/a/Hello;", builders)
      {"Hello", true}
      iex> SdmapUml.Prepare.step("org.a.Hello#getName()Ljava/lang/String;", builders)
      nil
  """
  @spec step(String.t(), builders()) :: prepared() | nil
  def step(key, builders) when map_size(builders) == 0 and is_binary(key), do: nil

  def step(key, builders) when is_binary(key) do
    with [class, rest] <- String.split(key, "#", parts: 2),
         {name, kind} <- Map.get(builders, class) do
      method = rest |> String.split("(", parts: 2) |> hd()

      case kind do
        :builder -> {name, method in @builds}
        :message when method in @starts -> {name, false}
        :message -> nil
      end
    else
      _ -> nil
    end
  end

  @doc """
  Joins the messages of consecutive calls: each message once, in the
  order it first comes, built if any call builds it.
  """
  @spec join([prepared()], [prepared()]) :: [prepared()]
  def join(prepared, more) do
    Enum.reduce(more, prepared, fn {name, built}, acc ->
      case List.keyfind(acc, name, 0) do
        nil -> acc ++ [{name, built}]
        {^name, was} -> List.keyreplace(acc, name, 0, {name, was or built})
      end
    end)
  end

  @doc """
  The label of a step: "Prepare " and the names of its messages.

      iex> SdmapUml.Prepare.label([{"Hello", true}, {"Order", false}])
      "Prepare Hello, Order"
  """
  @spec label([prepared()]) :: String.t()
  def label(prepared), do: "Prepare " <> Enum.map_join(prepared, ", ", &elem(&1, 0))

  @doc """
  What a step results in: each message it builds, and the builder
  (`<message>.Builder`) of each one it does not.

      iex> SdmapUml.Prepare.results([{"Hello", true}, {"Order", false}])
      ["Hello", "Order.Builder"]
  """
  @spec results([prepared()]) :: [String.t()]
  def results(prepared),
    do: for({name, built} <- prepared, do: if(built, do: name, else: name <> ".Builder"))
end
