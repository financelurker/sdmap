# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Layout.Arranged do
  @moduledoc """
  Where the boxes, lines and labels of diagrams lie, each arranged once.

  How a diagram is arranged depends only on the sizes of its boxes and labels and
  on which boxes its lines join, not on what the boxes say. `once/2` arranges what
  is the same in these only once, also over several renderings: `keeping/3` takes
  what the last one kept and gives what to keep for the next.

  To find a diagram takes a digest of it, which grows with its boxes and lines.
  """

  alias SdmapSdk.Parallel
  alias SdmapUml.Layout.{Diagram, Labels}

  @typedoc """
  A diagram without its content: the sizes of its boxes, the places in this list of the
  two boxes that each line joins, the width of each line's label, if it has one, the
  space between boxes and between layers, and the options of
  `SdmapUml.Layout.Diagram.arrange/5`.
  """
  @type diagram :: %{
          boxes: [{pos_integer(), pos_integer()}],
          edges: [{non_neg_integer(), non_neg_integer()}],
          labels: [pos_integer() | nil],
          gaps: {pos_integer(), pos_integer()},
          opts: keyword(boolean())
        }

  @typedoc """
  The size of a diagram, the places of its boxes, the points of each line and the
  place of its label, if it has one; no lines if it became a grid.
  """
  @type arranged :: %{
          width: non_neg_integer(),
          height: non_neg_integer(),
          places: [{non_neg_integer(), non_neg_integer()}],
          lines: [{[Labels.point()], Labels.point() | nil}],
          grid: boolean()
        }

  @typedoc "Diagrams that are arranged, by their digests."
  @type kept :: %{binary() => arranged()}

  @doc """
  What `fun` gives, and the diagrams that it arranged or took from `kept`, those of
  the last rendering. `beside?`: whether `each/3` may use processes of its own.
  """
  @spec keeping(kept(), (-> result), boolean()) :: {result, kept()} when result: term()
  def keeping(kept, fun, beside? \\ false) do
    # Tables, which the processes of `each/3` read and write without a copy of all.
    known = :ets.new(__MODULE__, [:public, read_concurrency: true])
    used = :ets.new(__MODULE__, [:public, write_concurrency: true])
    :ets.insert(known, Map.to_list(kept))
    Process.put(__MODULE__, %{known: known, used: used, beside?: beside?})

    try do
      result = fun.()
      {result, used |> :ets.tab2list() |> Map.new()}
    after
      Process.delete(__MODULE__)
      Enum.each([known, used], &:ets.delete/1)
    end
  end

  @doc """
  What `fun` gives for each item, in their order. Within `keeping/3`, those that are
  `large?` are worked on beside the others.
  """
  @spec each([item], (item -> result), (item -> boolean())) :: [result]
        when item: term(), result: term()
  def each(items, fun, large?) do
    case Process.get(__MODULE__) do
      %{beside?: true} = state ->
        items
        |> Enum.map(&Parallel.async(within(state, fun, &1), large?.(&1)))
        |> Enum.map(&Parallel.await/1)

      _ ->
        Enum.map(items, fun)
    end
  end

  defp within(state, fun, item) do
    fn ->
      Process.put(__MODULE__, state)
      fun.(item)
    end
  end

  @doc "A diagram as it is arranged; within `keeping/3`, one that is known as it was."
  @spec once(diagram()) :: arranged()
  def once(diagram) do
    case Process.get(__MODULE__) do
      nil ->
        arrange(diagram)

      %{known: known, used: used} ->
        key = :crypto.hash(:sha256, :erlang.term_to_binary(diagram, [:deterministic]))
        arranged = found(used, key) || found(known, key) || arrange(diagram)
        :ets.insert(used, {key, arranged})
        arranged
    end
  end

  defp found(table, key) do
    case :ets.lookup(table, key) do
      [{_key, arranged}] -> arranged
      [] -> nil
    end
  end

  defp arrange(%{boxes: boxes, labels: labels, gaps: {gap, layer_gap}} = diagram) do
    arranged =
      boxes
      |> Enum.with_index(fn {w, h}, i -> {i, w, h} end)
      |> Diagram.arrange(diagram.edges, gap, layer_gap, [
        {:label_widths, Enum.map(labels, &(&1 || 0))} | diagram.opts
      ])

    places = for i <- 0..(length(boxes) - 1)//1, do: arranged.positions[i]

    lines =
      Enum.zip_with(arranged.paths, labels, fn path, width ->
        %{points: path.points, levels: nil, width: width, on: path.label_on, at: nil}
      end)

    around = Enum.zip_with(places, boxes, fn {x, y}, {w, h} -> {x, y, w, h} end)

    %{
      width: arranged.width,
      height: arranged.height,
      places: places,
      lines: lines |> Enum.map(& &1.points) |> Enum.zip(Labels.place(lines, around)),
      grid: arranged.grid
    }
  end
end
