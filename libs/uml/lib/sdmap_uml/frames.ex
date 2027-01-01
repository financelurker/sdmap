# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Frames do
  @moduledoc """
  The blocks of a method's control flow (`SdmapReach.Blocks`) as the frames
  of a sequence diagram, for every diagram that draws them: `opt`
  and `alt` for what runs under conditions, `loop` for what is repeated,
  `critical` for what an exception may stop, with a part for each
  `catch`, and `break` where a method ends or a loop is left early, with a
  text saying which.

  `read/2` gives the frames for any notation, `lines/5` those of Mermaid.
  """

  alias SdmapReach.{Blocks, EachElement, Words}
  alias SdmapSdk.Element
  alias SdmapUml.Mermaid

  @typedoc """
  A node, a frame with its parts, each with the text that says when it runs, or
  how the steps before it end, with the text that says so.
  """
  @type frame ::
          {:node, non_neg_integer()}
          | {:frame, String.t(), [{String.t(), [frame()]}]}
          | {:ends, :leave | :return | :throw | :fail, String.t()}

  @doc "The frames of the `blocks` of `method`."
  @spec read([Blocks.block()], Element.t()) :: [frame()]
  def read(blocks, method) do
    context = %{method: method, nodes: method.attributes["control_flow"]["nodes"]}
    frames(blocks, context)
  end

  @doc "What a diagram says where no blocks can be told (`SdmapReach.Blocks.of/2`)."
  @spec no_blocks() :: String.t()
  def no_blocks, do: "in the order of the code, without its branches"

  @doc """
  The lines of the `blocks` of `method`, whose notes stand over the
  participant `from`. `at_node` gives the lines of what stands at a node;
  a state goes through all calls, in the order of the lines.
  """
  @spec lines([Blocks.block()], Element.t(), String.t(), state, at_node) :: {[String.t()], state}
        when state: term(),
             at_node: (non_neg_integer(), state -> {[String.t()], state})
  def lines(blocks, method, from, state, at_node),
    do: blocks |> read(method) |> Enum.flat_map_reduce(state, &line(&1, {from, at_node}, &2))

  @doc "The lines one step further in."
  @spec indent([String.t()]) :: [String.t()]
  def indent(lines), do: Enum.map(lines, &if(is_binary(&1), do: "  " <> &1, else: &1))

  defp line({:node, i}, {_from, at_node}, state), do: at_node.(i, state)

  defp line({:ends, _how, text}, {from, _at_node}, state),
    do: {["  Note over #{from}: #{Mermaid.escape(text)}"], state}

  defp line({:frame, name, parts}, context, state) do
    {lines, state} =
      parts
      |> Enum.with_index()
      |> Enum.flat_map_reduce(state, fn {{text, on}, i}, state ->
        {lines, state} = Enum.flat_map_reduce(on, state, &line(&1, context, &2))
        name = if i == 0, do: name, else: next(name)
        {["  #{name} #{Mermaid.escape_wrapped(text)}" | indent(lines)], state}
      end)

    {lines ++ ["  end"], state}
  end

  # The word before each part of a fragment behind its first.
  defp next("alt"), do: "else"
  defp next("critical"), do: "option"

  defp frames(blocks, context), do: Enum.map(blocks, &frame(&1, context))

  defp frame({:node, i}, _context), do: {:node, i}

  defp frame({:choice, [{condition, on}]}, context) do
    name = if ends?(List.last(on)), do: "break", else: "opt"
    {:frame, name, [{"if " <> words(condition, context), frames(on, context)}]}
  end

  defp frame({:choice, ways}, context) do
    parts = for {way, on} <- ways, do: {"if " <> words(way, context), frames(on, context)}
    {:frame, "alt", parts}
  end

  defp frame({:loop, place, condition, on}, context),
    do: {:frame, "loop", [{repeated(place, condition, on, context), frames(on, context)}]}

  defp frame({:each, what, on}, context) do
    name = if is_map(what), do: "loop", else: "opt"
    {:frame, name, [{EachElement.text(what), frames(on, context)}]}
  end

  defp frame({:try, on, options}, context) do
    caught =
      for {names, on} <- options,
          do: {"if #{Words.caught(names)} is thrown", frames(on, context)}

    {:frame, "critical", [{"until an exception", frames(on, context)} | caught]}
  end

  defp frame(:leave, _context), do: {:ends, :leave, "leaves the loop"}

  defp frame({:end, how}, %{method: %{name: method}}) do
    text =
      case how do
        :return -> "#{method} ends here"
        :throw -> "#{method} ends with an exception"
        :fail -> "leaves the block with an exception"
      end

    {:ends, how, text}
  end

  defp ends?(block), do: block == :leave or match?({:end, _}, block)

  defp repeated(:after, condition, _on, context) when condition != nil,
    do: "at least once, while #{words(condition, context)}"

  defp repeated(:before, condition, _on, context) when condition != nil,
    do: "while #{words(condition, context)}"

  defp repeated(_place, nil, on, _context),
    do: if(left?(on), do: "until it is left below", else: "without end")

  defp left?(blocks) do
    Enum.any?(blocks, fn
      {:choice, ways} -> Enum.any?(ways, fn {_, on} -> left?(on) end)
      {:try, on, options} -> left?(on) or Enum.any?(options, fn {_, on} -> left?(on) end)
      block -> ends?(block)
    end)
  end

  defp words(condition, context),
    do: Words.text(condition, context.nodes) || "a condition too long to show holds"
end
