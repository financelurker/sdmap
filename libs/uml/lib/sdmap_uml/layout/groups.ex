# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Layout.Groups do
  @moduledoc """
  Places the contracts that the behaviours of a bean use or bring about
  beside it ("Uses & effects"), in a frame for each set of behaviours that
  use the same ones (see `t:SdmapUml.Layout.Box.group/0`), so that one line
  leads to each frame instead of one to each contract.

  The frames start at the top of the behaviours. First comes what only
  code in front of the behaviours uses (`ahead`, see `SdmapUml.Use`). Of a
  bean with few behaviours the frames that most of them use come first; of
  one with many, those whose behaviours lie highest, so that the lines stay
  short. Contracts lie in rows of up to three, in as few columns as
  keep the frames within the height of the behaviours; frames that fit
  into a row together share it.

  What kind a contract is plays no part: only who uses it, and how high it
  is drawn. The run time grows linearly with the contracts, the behaviours
  that use them, and the behaviours.
  """

  @ahead_title "Effects of code in front"
  @columns 1..3
  # Of more behaviours than this, a title names the first ones only.
  @named 6

  @typedoc """
  What a layout is made of: the box's right border `x`, the `top` of the
  behaviours and the `room` below it, the behaviours' `names` and the
  heights `ports` where their lines start, how `many` behaviours count as
  few, and the measures of a contract and of text.
  """
  @type opts :: %{
          x: integer(),
          top: integer(),
          room: integer(),
          names: [String.t()],
          ports: [integer()],
          many: pos_integer(),
          contract_w: pos_integer(),
          pad: pos_integer(),
          line_height: pos_integer()
        }

  @typedoc "A contract to place: its use, the behaviours that use it, their mean height."
  @type contract :: %{
          use: SdmapUml.Use.t(),
          users: [non_neg_integer()],
          at: integer(),
          slot: integer()
        }

  @doc """
  The region that holds the `contracts` (sorted), which are not empty.
  """
  @spec place([contract(), ...], opts()) :: SdmapUml.Layout.Box.region()
  def place(contracts, opts) do
    near = for y <- opts.ports, d <- -opts.pad..opts.pad, into: MapSet.new(), do: y + d
    names = List.to_tuple(opts.names)
    groups = groups(contracts, length(opts.names) <= opts.many)
    lanes = Enum.count(groups, &(&1.users != []))
    x = opts.x + (lanes + 3) * opts.pad

    groups =
      groups
      |> Enum.map(&Map.put(&1, :title, title(&1.users, names)))
      |> with_lanes(opts.x + lanes * opts.pad, opts.pad)

    opts = Map.merge(opts, %{x: x, near: near})
    {placed, bottom} = in_columns(groups, opts)

    %{
      x: x,
      y: opts.top,
      w: (placed |> Enum.map(fn {g, _} -> g.x + g.w end) |> Enum.max()) - x,
      h: bottom - opts.top,
      title: "Uses & effects",
      items: Enum.flat_map(placed, &elem(&1, 1)),
      groups: Enum.map(placed, &elem(&1, 0))
    }
  end

  # The contracts by the behaviours that use them, those of code in front,
  # which no behaviour has a line to, first.
  defp groups(contracts, few?) do
    contracts
    |> Enum.group_by(&if(&1.use.ahead, do: [], else: &1.users))
    |> Enum.sort_by(fn
      {[], _} -> {0, 0, 0, []}
      {users, _} when few? -> {1, -length(users), 0, users}
      {users, [c | _]} -> {1, c.at, -length(users), users}
    end)
    |> Enum.map(fn {users, contracts} -> %{users: users, contracts: contracts} end)
  end

  defp title([], _names), do: @ahead_title
  defp title(_users, names) when tuple_size(names) == 1, do: "Uses & effects"

  defp title(users, names) do
    n = length(users)
    first = users |> Enum.take(@named) |> Enum.map_join(", ", &elem(names, &1))

    cond do
      n == tuple_size(names) and n == 2 -> "Used by both"
      n == tuple_size(names) -> "Used by all #{n}"
      n <= 2 -> "Used by #{first}"
      n <= @named -> "Used by #{n}: #{first}"
      true -> "Used by #{n}: #{first}, …"
    end
  end

  # A lane for the line to each frame, that of the first frame nearest to
  # the frames, so that the lines cross little.
  defp with_lanes(groups, x, pad) do
    {groups, _} =
      Enum.map_reduce(groups, x, fn
        %{users: []} = g, x -> {Map.put(g, :lane, nil), x}
        g, x -> {Map.put(g, :lane, x), x - pad}
      end)

    groups
  end

  defp in_columns(groups, opts) do
    Enum.reduce_while(@columns, nil, fn columns, _ ->
      {_, bottom} = found = shelves(groups, columns, opts)
      if bottom - opts.top <= opts.room, do: {:halt, found}, else: {:cont, found}
    end)
  end

  # Frames next to each other as long as they have at most `columns`
  # contracts side by side, one such shelf below the other.
  defp shelves(groups, columns, opts) do
    groups
    |> Enum.map(&Map.put(&1, :columns, min(columns, length(&1.contracts))))
    |> Enum.chunk_while(
      {[], 0},
      fn g, {shelf, used} ->
        if used + g.columns <= columns,
          do: {:cont, {[g | shelf], used + g.columns}},
          else: {:cont, Enum.reverse(shelf), {[g], g.columns}}
      end,
      fn {shelf, _} -> {:cont, Enum.reverse(shelf), nil} end
    )
    |> Enum.flat_map_reduce(opts.top - 2 * opts.pad, &shelf(&1, &2, opts))
  end

  # A shelf below `free`. All its frames have rows of the same heights, so
  # that a line can run between two rows right across them. The line to its
  # first frame enters that from the left, those to the others come from
  # above, through the gap above the shelf (of the first shelf, from the top
  # of the behaviours on, below the header of the box).
  defp shelf([first | others] = shelf, free, opts) do
    %{pad: pad, near: near} = opts
    above = Enum.count(others, & &1.lane)
    step = div(2 * pad, 3)

    gap =
      if above > 0,
        do: clear(max(free + pad, opts.top), step * (above - 1), near, pad),
        else: free + pad

    y = gap + step * max(above - 1, 0) + pad
    rows = row_offsets(shelf)

    {placed, _} =
      Enum.map_reduce(shelf, {opts.x, above}, fn g, {x, left} ->
        {frame, items} = frame(g, x, y, rows, opts)

        {points, left} =
          cond do
            g.lane == nil ->
              {nil, left}

            g == first ->
              at = clear(y + opts.line_height, 0, near, pad)
              {[{g.lane, at}, {x, at}], left}

            # The farther a frame, the higher its line, so that none
            # crosses another.
            true ->
              at = gap + step * (left - 1)
              to = x + frame.w - 2 * pad
              {[{g.lane, at}, {to, at}, {to, y}], left - 1}
          end

        {{Map.put(frame, :line, points), items}, {x + frame.w + pad, left}}
      end)

    {placed, placed |> Enum.map(fn {g, _} -> g.y + g.h end) |> Enum.max()}
  end

  # The first height from `y` on where a line, and one `more` below it, is
  # clear of the lines that leave the behaviours: one that ran on from such
  # a line would say that this behaviour uses the frame.
  defp clear(y, more, near, pad) do
    Enum.find(y..(y + 4 * pad), y, &(&1 not in near and (&1 + more) not in near))
  end

  # Where each row of a shelf starts below the first one: as high as the
  # highest contract in it, in any of the frames.
  defp row_offsets(shelf) do
    heights =
      for g <- shelf,
          {row, i} <- g.contracts |> Enum.chunk_every(g.columns) |> Enum.with_index(),
          reduce: %{} do
        acc ->
          h = row |> Enum.map(& &1.slot) |> Enum.max()
          Map.update(acc, i, h, &max(&1, h))
      end

    {offsets, _} =
      Enum.map_reduce(0..(map_size(heights) - 1), 0, &{{&1, &2}, &2 + heights[&1]})

    Map.new(offsets)
  end

  defp frame(g, x, y, rows, opts) do
    %{pad: pad, contract_w: w, line_height: lh} = opts

    items =
      for {row, i} <- g.contracts |> Enum.chunk_every(g.columns) |> Enum.with_index(),
          {c, j} <- Enum.with_index(row) do
        Map.merge(Map.from_struct(c.use), %{
          users: c.users,
          x: x + pad + j * (w + pad),
          y: y + lh + pad + rows[i],
          w: w,
          h: c.slot - pad
        })
      end

    bottom = items |> Enum.map(&(&1.y + &1.h)) |> Enum.max()

    {%{
       x: x,
       y: y,
       w: g.columns * (w + pad) + pad,
       h: bottom + pad - y,
       title: g.title,
       users: g.users,
       items: length(items)
     }, items}
  end
end
