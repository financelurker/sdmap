# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Frames do
  @moduledoc """
  The blocks of a method's control flow (`SdmapReach.Blocks`) as the frames
  of a Mermaid sequence diagram, for every diagram that draws them: `opt`
  and `alt` for what runs under conditions, `loop` for what is repeated,
  `critical` for what an exception may stop, with an `option` for each
  `catch`, and `break` where a method ends or a loop is left early, with a
  note saying which.

  The lines are those of the blocks and of what stands at their nodes.
  """

  alias SdmapReach.{Blocks, Words}
  alias SdmapSdk.Element
  alias SdmapUml.Mermaid

  @doc """
  The lines of the `blocks` of `method`, whose notes stand over the
  participant `from`. `at_node` gives the lines of what stands at a node;
  a state goes through all calls, in the order of the lines.
  """
  @spec lines([Blocks.block()], Element.t(), String.t(), state, at_node) :: {[String.t()], state}
        when state: term(),
             at_node: (non_neg_integer(), state -> {[String.t()], state})
  def lines(blocks, method, from, state, at_node) do
    context = %{
      from: from,
      method: method,
      nodes: method.attributes["control_flow"]["nodes"],
      at_node: at_node
    }

    Enum.flat_map_reduce(blocks, state, &block(&1, context, &2))
  end

  @doc "The lines one step further in."
  @spec indent([String.t()]) :: [String.t()]
  def indent(lines), do: Enum.map(lines, &if(is_binary(&1), do: "  " <> &1, else: &1))

  defp blocks(blocks, context, state) do
    {lines, state} = Enum.flat_map_reduce(blocks, state, &block(&1, context, &2))
    {indent(lines), state}
  end

  defp block({:node, i}, context, state), do: context.at_node.(i, state)

  defp block({:choice, [{condition, on}]}, context, state) do
    kind = if ends?(List.last(on)), do: "break", else: "opt"
    {lines, state} = blocks(on, context, state)
    {["  #{kind} #{guard(condition, context)}"] ++ lines ++ ["  end"], state}
  end

  defp block({:choice, ways}, context, state) do
    {lines, state} =
      ways
      |> Enum.with_index()
      |> Enum.flat_map_reduce(state, fn {{condition, on}, i}, state ->
        {lines, state} = blocks(on, context, state)
        kind = if i == 0, do: "alt", else: "else"
        {["  #{kind} #{guard(condition, context)}" | lines], state}
      end)

    {lines ++ ["  end"], state}
  end

  defp block({:loop, place, condition, on}, context, state) do
    {lines, state} = blocks(on, context, state)
    {["  loop #{repeated(place, condition, on, context)}"] ++ lines ++ ["  end"], state}
  end

  defp block({:try, on, options}, context, state) do
    {lines, state} = blocks(on, context, state)

    {caught, state} =
      Enum.flat_map_reduce(options, state, fn {names, on}, state ->
        {lines, state} = blocks(on, context, state)
        name = Mermaid.escape_wrapped("if #{Words.caught(names)} is thrown")
        {["  option #{name}" | lines], state}
      end)

    {["  critical until an exception"] ++ lines ++ caught ++ ["  end"], state}
  end

  defp block(:leave, context, state), do: {[note(context.from, "leaves the loop")], state}

  defp block({:end, how}, context, state) do
    method = context.method.name

    text =
      case how do
        :return -> "#{method} ends here"
        :throw -> "#{method} ends with an exception"
        :fail -> "leaves the block with an exception"
      end

    {[note(context.from, text)], state}
  end

  defp ends?(block), do: block == :leave or match?({:end, _}, block)

  defp repeated(place, condition, _on, context) when condition != nil do
    text = Mermaid.escape_wrapped("while #{words(condition, context)}")
    if place == :after, do: "at least once, #{text}", else: text
  end

  defp repeated(_place, nil, on, _context),
    do: if(left?(on), do: "until it is left below", else: "without end")

  defp left?(blocks) do
    Enum.any?(blocks, fn
      {:choice, ways} -> Enum.any?(ways, fn {_, on} -> left?(on) end)
      {:try, on, options} -> left?(on) or Enum.any?(options, fn {_, on} -> left?(on) end)
      block -> ends?(block)
    end)
  end

  defp guard(condition, context), do: Mermaid.escape_wrapped("if #{words(condition, context)}")

  defp words(condition, context),
    do: Words.text(condition, context.nodes) || "a condition too long to show holds"

  defp note(at, text), do: "  Note over #{at}: #{Mermaid.escape(text)}"
end
