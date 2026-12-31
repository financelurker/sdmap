# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaFlow.EnumConstants do
  @moduledoc """
  What the constants of an enum are created with, and so what their fields hold:

      enum Status {
        PAID(2, "paid");
        Status(int code, String text) { this.code = code; this.text = text; }
      }

  `created/3` gives `PAID` its constructor with `2` and `"paid"`, `given/5` follows
  these to the field, through the constructors that call each other, and
  `constructed?/3` says whether nothing else writes the field, so that this is its value
  for good. `flow` gives what a method does with texts (`t:SdmapJavaArchive.TextFlow.t/0`),
  or nil. Each answer reads the methods of one class; who asks often keeps it.
  """

  alias SdmapJavaArchive.{Addresses, TextFlow}
  alias SdmapJavaFlow.Classes
  alias SdmapSdk.Element

  @typedoc "What a method does with texts, or nil if that is not known."
  @type flow :: (Element.t() -> TextFlow.t() | nil)

  @doc """
  The classes whose objects may be constants of an enum: the enums, the classes of
  their constants, and what they extend and implement.
  """
  @spec classes(Classes.t()) :: MapSet.t(String.t())
  def classes(java) do
    for {_, type} <- java.types,
        chain = Classes.hierarchy(java, type),
        Enum.any?(chain, &(&1.attributes["super"] == "java.lang.Enum")),
        t <- chain,
        into: MapSet.new(),
        do: t.key
  end

  @doc "The constants of the class, each with its constructor and what that is given."
  @spec created(Classes.t(), String.t(), flow()) :: %{
          Addresses.member() => {Addresses.member(), [TextFlow.value() | nil]}
        }
  def created(java, class, flow) do
    for method <- Classes.methods(java, java.types[class]),
        Classes.method_name(method) == "<clinit>",
        %{writes: writes} <- [flow.(method)],
        {member, [{:new, constructor, arguments}]} <- writes,
        into: %{},
        do: {member, {constructor, arguments}}
  end

  @doc "Whether only constructors write the field."
  @spec constructed?(Classes.t(), Addresses.member(), flow()) :: boolean()
  def constructed?(java, {class, _, _} = member, flow) do
    Enum.all?(Classes.methods(java, java.types[class]), fn method ->
      does = flow.(method)

      Classes.method_name(method) == "<init>" or does == nil or
        not Enum.any?(does.writes, &match?({^member, _}, &1))
    end)
  end

  @doc "What the constructor stores in the field, or the one that it calls."
  @spec given(
          Classes.t(),
          Addresses.member(),
          [TextFlow.value() | nil],
          Addresses.member(),
          flow()
        ) ::
          [TextFlow.value() | nil]
  def given(java, constructor, arguments, member, flow),
    do: given(java, constructor, arguments, member, flow, [])

  defp given(java, {class, "<init>", descriptor} = constructor, arguments, member, flow, seen) do
    with false <- constructor in seen,
         %Element{} = method <- Classes.method(java, "#{class}#<init>#{descriptor}"),
         %{} = does <- flow.(method) do
      own = for {^member, value} <- does.writes, do: TextFlow.substitute(value, arguments)

      seen = [constructor | seen]
      if own == [], do: given_on(java, does, arguments, member, flow, seen), else: own
    else
      _ -> []
    end
  end

  defp given_on(java, does, arguments, member, flow, seen) do
    for %{call: {_, "<init>", _} = next, on: :this} = call <- does.calls,
        passed = Enum.map(call.arguments, &TextFlow.substitute(&1, arguments)),
        value <- given(java, next, passed, member, flow, seen),
        do: value
  end
end
