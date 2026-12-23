# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Structure.Route do
  @moduledoc """
  Orthogonal routing of the lines of a diagram around its boxes, after
  the method of Wybrow, Marriott and Stuckey ("Orthogonal Connector
  Routing", Graph Drawing 2009), in integer units.

  **Obstacles.** Each box, grown by the clearance on every side, is an
  obstacle that no line enters, apart from the short stub from a port
  straight out through the clearance.

  **Grid.** The coordinates that matter are the sides of the obstacles,
  the middles between neighbouring ones, and the ends of the stubs. A
  line runs along these coordinates only: between two neighbouring
  coordinates it may run wherever the middle of that step lies outside
  every obstacle.

  **Search.** Each line is the cheapest path from the end of its start
  stub to the end of its finish stub: its length, a penalty for each bend
  and one for each line that it crosses of those routed before. The
  search is A* with twice the Manhattan distance (plus one bend where the
  end is in neither row nor column) as the estimate, which finds a path
  close to the cheapest in a fraction of the steps; a search that takes
  too many steps gives up, and the line then runs straight with one bend.
  Lines are routed in a fixed order, shortest first, then by key.

  **Nudging.** Parts of several lines that run on the same coordinate
  and overlap are spread apart, evenly, as far as the room between the
  boxes beside them allows, in the order of where they come from and go
  to, so that they cross as little as possible.

  **Easing.** The cheapest path hugs the obstacles. At the end each part
  between the stubs moves on to twice the clearance from the boxes beside
  it, or to the middle where they are closer together, unless that brings
  it too close to another line or makes it cross more of them.

  The result is a pure function of the boxes and the requests.
  """

  @typedoc "A box: its id and where it lies."
  @type box :: %{id: term(), x: integer(), y: integer(), w: integer(), h: integer()}

  @typedoc "The way a port faces out of its box."
  @type dir :: :up | :down | :left | :right

  @typedoc """
  A line to route: its key (unique and sortable), and its two ports, each
  a point on the border of a box and the way it faces out of the box.
  """
  @type request :: %{
          key: term(),
          start: {integer(), integer(), dir()},
          finish: {integer(), integer(), dir()}
        }

  @typedoc "The options: `clearance` around boxes, `spacing` of parallel lines."
  @type opts :: [
          clearance: pos_integer(),
          spacing: pos_integer(),
          avoid: [[{integer(), integer()}]]
        ]

  @bend 60
  @cross 40
  @tries [{2, 3_000}, {5, 200_000}]

  @doc """
  The points of each line, by key, from its start port to its finish
  port. `avoid` names lines already drawn (as lists of points) that the
  new ones cross only at a cost; they are not moved.
  """
  @spec route([box()], [request()], opts()) :: %{term() => [{integer(), integer()}]}
  def route(boxes, requests, opts \\ []) do
    c = Keyword.get(opts, :clearance, 20)
    spacing = Keyword.get(opts, :spacing, 12)
    obstacles = Enum.map(boxes, &grow(&1, c))

    stubs = Map.new(requests, &{&1.key, {stub(&1.start, c), stub(&1.finish, c)}})
    {xs, ys} = coordinates(obstacles, Map.values(stubs))
    grid = %{xs: List.to_tuple(xs), ys: List.to_tuple(ys), xi: index(xs), yi: index(ys)}
    blocked = blocked(grid, obstacles)

    fixed = opts |> Keyword.get(:avoid, []) |> Enum.reduce(%{}, &occupy(&2, grid, &1))

    {routes, _} =
      requests
      |> Enum.sort_by(fn r -> {distance(r.start, r.finish), r.key} end)
      |> Enum.reduce({%{}, fixed}, fn r, {routes, drawn} ->
        {s, f} = stubs[r.key]

        path =
          quick(grid, blocked, s, f, drawn) || search(grid, blocked, s, f, drawn) ||
            fallback(s, f)

        points = simplify([point(r.start)] ++ path ++ [point(r.finish)])
        {Map.put(routes, r.key, points), occupy(drawn, grid, points)}
      end)

    nudged = nudge(routes, boxes, spacing, c)

    # Parts are spread along one axis at a time, so a line's parts can
    # together move into a box; such a line keeps its route unspread.
    nudged
    |> Map.new(fn {key, points} ->
      if into_box?(points, boxes) and not into_box?(routes[key], boxes),
        do: {key, routes[key]},
        else: {key, points}
    end)
    |> ease(boxes, Keyword.get(opts, :avoid, []), 2 * c, spacing)
  end

  ## Easing

  # Each inner part, line by line, moves away from the boxes beside it,
  # in a few rounds, since a line that moves makes room for others.
  defp ease(routes, boxes, avoid, wanted, spacing) do
    keys = routes |> Map.keys() |> Enum.sort()
    fixed = Enum.flat_map(avoid, &parts/1)
    parts = Map.new(routes, fn {key, points} -> {key, parts(points)} end)

    {routes, _parts} =
      for _ <- 1..3, key <- keys, reduce: {routes, parts} do
        {routes, parts} ->
          others = parts |> Map.delete(key) |> Map.values() |> Enum.concat() |> Enum.concat(fixed)
          points = ease_line(routes[key], boxes, others, wanted, spacing)
          {Map.put(routes, key, points), Map.put(parts, key, parts(points))}
      end

    routes
  end

  # A part of length zero runs along no axis; moving it would tilt the line.
  defp ease_line([_, _, _, _ | _] = points, boxes, others, wanted, spacing) do
    1..(length(points) - 3)//1
    |> Enum.reduce(points, fn k, points ->
      if Enum.at(points, k) == Enum.at(points, k + 1),
        do: points,
        else: ease_part(points, k, boxes, others, wanted, spacing)
    end)
    |> simplify()
  end

  # A line without inner parts stays, even one whose ports coincide.
  defp ease_line(points, _boxes, _others, _wanted, _spacing), do: points

  # The part from point k on goes to the nearest place that is `wanted`
  # away from the boxes, or the middle between them, and the spacing away
  # from the lines beside it, on either side of them. It stays if at all
  # such places the line would run into a box or cross more lines.
  defp ease_part(points, k, boxes, others, wanted, spacing) do
    {axis, at, lo, hi} = points |> Enum.slice(k, 2) |> parts() |> hd()
    {box_lo, box_hi} = room(axis, at, lo, hi, boxes, div(wanted, 2))
    margin = min(wanted, div(box_hi - box_lo, 2))
    {low, high} = {box_lo + margin, box_hi - margin}

    # Only the part and its two neighbours change, within this window.
    around = Enum.slice(points, k - 1, 4)
    near = near(others, around, axis, low - spacing, high + spacing)
    beside = for {^axis, a, l, h} <- near, l < hi and h > lo, do: a

    free? = fn to ->
      to >= low and to <= high and Enum.all?(beside, &(abs(&1 - to) >= spacing))
    end

    if free?.(at) and not into_box?(points, boxes),
      do: points,
      else: move_part(points, k, {axis, at, low, high}, boxes, near, beside, free?, spacing)
  end

  defp move_part(points, k, {axis, at, low, high}, boxes, near, beside, free?, spacing) do
    before = crossings(Enum.slice(points, k - 1, 4), near)

    [at |> max(low) |> min(high) | Enum.flat_map(beside, &[&1 - spacing, &1 + spacing])]
    |> Enum.filter(free?)
    |> Enum.sort_by(&{abs(&1 - at), &1})
    |> Enum.find_value(points, fn to ->
      move = {axis, to - at}

      moved =
        points |> List.update_at(k, &shift(&1, move)) |> List.update_at(k + 1, &shift(&1, move))

      if crossings(Enum.slice(moved, k - 1, 4), near) <= before and not into_box?(moved, boxes),
        do: moved
    end)
  end

  # The parts of other lines that touch the box around `points`, stretched
  # to `low` and `high` across the axis.
  defp near(others, points, axis, low, high) do
    {xs, ys} = Enum.unzip(points)
    {xs, ys} = if axis == :v, do: {[low, high | xs], ys}, else: {xs, [low, high | ys]}
    {x1, x2} = Enum.min_max(xs)
    {y1, y2} = Enum.min_max(ys)

    Enum.filter(others, fn
      {:v, x, lo, hi} -> x >= x1 and x <= x2 and lo <= y2 and hi >= y1
      {:h, y, lo, hi} -> y >= y1 and y <= y2 and lo <= x2 and hi >= x1
    end)
  end

  # The parts of a line: the axis each runs along, where, and its span.
  defp parts(points) do
    for [{x1, y1}, {x2, y2}] <- Enum.chunk_every(points, 2, 1, :discard) do
      if x1 == x2,
        do: {:v, x1, min(y1, y2), max(y1, y2)},
        else: {:h, y1, min(x1, x2), max(x1, x2)}
    end
  end

  defp crossings(points, others) do
    own = parts(points)

    Enum.sum_by(others, fn {axis, at, lo, hi} ->
      Enum.count(own, fn {a, t, l, h} ->
        a != axis and l <= at and at <= h and lo <= t and t <= hi
      end)
    end)
  end

  defp point({x, y, _dir}), do: {x, y}

  defp distance({x1, y1, _}, {x2, y2, _}), do: abs(x1 - x2) + abs(y1 - y2)

  defp grow(%{x: x, y: y, w: w, h: h}, c), do: {x - c, y - c, x + w + c, y + h + c}

  # The end of a port's stub, just outside the clearance, and the way out.
  defp stub({x, y, :up}, c), do: {x, y - c, :up}
  defp stub({x, y, :down}, c), do: {x, y + c, :down}
  defp stub({x, y, :left}, c), do: {x - c, y, :left}
  defp stub({x, y, :right}, c), do: {x + c, y, :right}

  ## Grid

  defp coordinates(obstacles, stubs) do
    lefts = Enum.flat_map(obstacles, fn {x1, _, x2, _} -> [x1, x2] end)
    tops = Enum.flat_map(obstacles, fn {_, y1, _, y2} -> [y1, y2] end)
    ends = Enum.flat_map(stubs, fn {{x1, y1, _}, {x2, y2, _}} -> [{x1, y1}, {x2, y2}] end)

    xs = Enum.uniq(with_middles(Enum.uniq(lefts) |> Enum.sort()) ++ Enum.map(ends, &elem(&1, 0)))
    ys = Enum.uniq(with_middles(Enum.uniq(tops) |> Enum.sort()) ++ Enum.map(ends, &elem(&1, 1)))
    {Enum.sort(xs), Enum.sort(ys)}
  end

  # The middles between neighbouring coordinates, so that a line can run
  # down the middle of a channel; and room around the whole.
  defp with_middles([]), do: []

  defp with_middles(cs) do
    middles =
      cs
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.filter(fn [a, b] -> b - a > 8 end)
      |> Enum.map(fn [a, b] -> div(a + b, 2) end)

    first = hd(cs)
    last = List.last(cs)
    Enum.uniq([first - 40 | cs ++ middles] ++ [last + 40]) |> Enum.sort()
  end

  defp index(cs), do: cs |> Enum.with_index() |> Map.new()

  # The grid steps that run into an obstacle, as index ranges: by row j,
  # the ranges of i whose step to i + 1 is blocked; by column i, the
  # ranges of j whose step to j + 1 is blocked. A step between
  # neighbouring coordinates runs into an obstacle exactly when both its
  # ends lie within the obstacle's span and the line it runs on lies
  # strictly inside the other span (the obstacle's sides are coordinates).
  defp blocked(grid, obstacles) do
    rows =
      for {x1, y1, x2, y2} <- obstacles,
          {i1, i2} = {grid.xi[x1], grid.xi[x2]},
          j <- (grid.yi[y1] + 1)..(grid.yi[y2] - 1)//1,
          reduce: %{} do
        acc -> Map.update(acc, j, [{i1, i2}], &[{i1, i2} | &1])
      end

    cols =
      for {x1, y1, x2, y2} <- obstacles,
          {j1, j2} = {grid.yi[y1], grid.yi[y2]},
          i <- (grid.xi[x1] + 1)..(grid.xi[x2] - 1)//1,
          reduce: %{} do
        acc -> Map.update(acc, i, [{j1, j2}], &[{j1, j2} | &1])
      end

    %{rows: rows, cols: cols}
  end

  defp blocked?(blocked, i, j, ni, nj) when nj == j do
    lo = min(i, ni)
    Enum.any?(Map.get(blocked.rows, j, []), fn {a, b} -> lo >= a and lo + 1 <= b end)
  end

  defp blocked?(blocked, i, j, _ni, nj) do
    lo = min(j, nj)
    Enum.any?(Map.get(blocked.cols, i, []), fn {a, b} -> lo >= a and lo + 1 <= b end)
  end

  ## Quick paths

  # Most lines need no search: a straight line, one bend or two bends
  # through a free channel, with no other line crossed, is as cheap as
  # any path the search could find. The cheapest such path, if any; the
  # candidates in a fixed order, so that ties go the same way each time.
  defp quick(grid, blocked, {sx, sy, sdir}, {fx, fy, fdir}, drawn) do
    arrive = opposite(fdir)

    xs = for k <- span(grid.xi[sx], grid.xi[fx]), do: elem(grid.xs, k)
    ys = for k <- span(grid.yi[sy], grid.yi[fy]), do: elem(grid.ys, k)

    candidates =
      [[{sx, sy}, {fx, sy}, {fx, fy}], [{sx, sy}, {sx, fy}, {fx, fy}]] ++
        for(m <- xs, do: [{sx, sy}, {m, sy}, {m, fy}, {fx, fy}]) ++
        for m <- ys, do: [{sx, sy}, {sx, m}, {fx, m}, {fx, fy}]

    candidates
    |> Enum.map(&simplify/1)
    |> Enum.filter(&clear?(&1, sdir, arrive, grid, blocked, drawn))
    |> Enum.min_by(&(length(&1) - 2), fn -> nil end)
  end

  defp span(a, b) when a <= b, do: a..b//1
  defp span(a, b), do: b..a//1

  # Whether a path leaves without turning back, arrives the way its end
  # faces, runs through no obstacle and crosses no drawn line.
  defp clear?(points, sdir, arrive, grid, blocked, drawn) do
    dirs = points |> Enum.chunk_every(2, 1, :discard) |> Enum.map(fn [a, b] -> way(a, b) end)

    dirs != [] and hd(dirs) != opposite(sdir) and List.last(dirs) == arrive and
      dirs |> Enum.chunk_every(2, 1, :discard) |> Enum.all?(fn [a, b] -> b != opposite(a) end) and
      points
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.all?(fn [a, b] -> free?(a, b, grid, blocked, drawn) end)
  end

  defp way({x1, _}, {x2, _}) when x2 > x1, do: :right
  defp way({x1, _}, {x2, _}) when x2 < x1, do: :left
  defp way({_, y1}, {_, y2}) when y2 > y1, do: :down
  defp way(_, _), do: :up

  defp free?({x1, y1} = a, {x2, y2} = b, grid, blocked, drawn) do
    dir = way(a, b)
    {i1, j1, i2, j2} = {grid.xi[x1], grid.yi[y1], grid.xi[x2], grid.yi[y2]}

    steps =
      if j1 == j2,
        do: for(i <- step_range(i1, i2), do: {i, j1, i + sign(i2 - i1), j1}),
        else: for(j <- step_range(j1, j2), do: {i1, j, i1, j + sign(j2 - j1)})

    Enum.all?(steps, fn {i, j, ni, nj} ->
      not blocked?(blocked, i, j, ni, nj) and crossing(drawn, ni, nj, dir) == 0
    end)
  end

  defp step_range(a, b) when a < b, do: a..(b - 1)//1
  defp step_range(a, b), do: a..(b + 1)//-1

  defp sign(d) when d > 0, do: 1
  defp sign(_), do: -1

  ## Search

  defp search(grid, blocked, {sx, sy, sdir}, {fx, fy, fdir}, drawn) do
    start = {grid.xi[sx], grid.yi[sy], sdir}
    goal = {grid.xi[fx], grid.yi[fy]}
    arrive = opposite(fdir)

    h = fn i, j ->
      {x, y} = {elem(grid.xs, i), elem(grid.ys, j)}
      abs(x - fx) + abs(y - fy) + if(x != fx and y != fy, do: @bend, else: 0)
    end

    {si, sj, _} = start
    ctx = %{grid: grid, blocked: blocked, goal: goal, arrive: arrive, h: h, drawn: drawn}

    # A search that does not settle soon (where the line must cross
    # others and the search spreads out to find a way around) is done
    # again, greedier.
    Enum.find_value(@tries, fn {weight, limit} ->
      open = {{weight * h.(si, sj), 0, si, sj, dir_rank(sdir), sdir}, []}
      astar(open, %{start => 0}, %{}, Map.merge(ctx, %{weight: weight, limit: limit}), 0)
    end)
  end

  defp astar(open, best, came, ctx, steps) do
    if open == nil or steps > ctx.limit do
      nil
    else
      {{_f, g, i, j, _r, dir}, rest} = open
      open = meld_all(rest)
      state = {i, j, dir}

      cond do
        Map.get(best, state, :infinity) < g ->
          astar(open, best, came, ctx, steps + 1)

        {i, j} == ctx.goal ->
          path(came, state, ctx.grid, [])

        true ->
          {open, best, came} =
            Enum.reduce(
              neighbours(i, j, dir, ctx),
              {open, best, came},
              &relax(&1, &2, g, state, ctx)
            )

          astar(open, best, came, ctx, steps + 1)
      end
    end
  end

  # The open states are a pairing heap: `{smallest, heaps}`, or nil.
  defp meld(a, nil), do: a
  defp meld(nil, b), do: b
  defp meld({x, as}, {y, _} = b) when x < y, do: {x, [b | as]}
  defp meld(a, {y, bs}), do: {y, [a | bs]}

  defp meld_all([]), do: nil
  defp meld_all([a]), do: a
  defp meld_all([a, b | rest]), do: meld(meld(a, b), meld_all(rest))

  # Records a step to a neighbour if it reaches it cheaper than before.
  defp relax({ni, nj, nd, cost}, {open, best, came}, g, state, ctx) do
    ng = g + cost
    next = {ni, nj, nd}

    if ng < Map.get(best, next, :infinity) do
      f = ng + ctx.weight * ctx.h.(ni, nj)

      {meld({{f, ng, ni, nj, dir_rank(nd), nd}, []}, open), Map.put(best, next, ng),
       Map.put(came, next, state)}
    else
      {open, best, came}
    end
  end

  defp neighbours(i, j, dir, ctx) do
    for nd <- [:up, :down, :left, :right],
        nd != opposite(dir),
        {ni, nj} = move(i, j, nd),
        ni >= 0 and nj >= 0 and ni < tuple_size(ctx.grid.xs) and nj < tuple_size(ctx.grid.ys),
        not blocked?(ctx.blocked, i, j, ni, nj) do
      len =
        abs(elem(ctx.grid.xs, ni) - elem(ctx.grid.xs, i)) +
          abs(elem(ctx.grid.ys, nj) - elem(ctx.grid.ys, j))

      bend = if nd == dir, do: 0, else: @bend
      last = if {ni, nj} == ctx.goal and nd != ctx.arrive, do: @bend, else: 0

      {ni, nj, nd, len + bend + last + @cross * crossing(ctx.drawn, ni, nj, nd)}
    end
  end

  defp move(i, j, :up), do: {i, j - 1}
  defp move(i, j, :down), do: {i, j + 1}
  defp move(i, j, :left), do: {i - 1, j}
  defp move(i, j, :right), do: {i + 1, j}

  defp opposite(:up), do: :down
  defp opposite(:down), do: :up
  defp opposite(:left), do: :right
  defp opposite(:right), do: :left

  defp dir_rank(:up), do: 0
  defp dir_rank(:down), do: 1
  defp dir_rank(:left), do: 2
  defp dir_rank(:right), do: 3

  defp path(came, {i, j, _} = state, grid, acc) do
    acc = [{elem(grid.xs, i), elem(grid.ys, j)} | acc]

    case Map.get(came, state) do
      nil -> acc
      prev -> path(came, prev, grid, acc)
    end
  end

  # Where no path is found (or the search gives up): straight across.
  defp fallback({sx, sy, _}, {fx, fy, _}), do: [{sx, sy}, {sx, fy}, {fx, fy}]

  ## Crossings

  # The grid nodes that drawn lines run through, with the way they run
  # there (:h or :v), so that a step into such a node crosswise counts as
  # a crossing. Points off the grid are left out.
  defp occupy(drawn, grid, points) do
    points
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.reduce(drawn, fn [{x1, y1}, {x2, y2}], drawn ->
      cond do
        y1 == y2 and Map.has_key?(grid.yi, y1) ->
          j = grid.yi[y1]

          inner(grid.xs, min(x1, x2), max(x1, x2))
          |> Enum.reduce(drawn, &Map.update(&2, {&1, j}, [:h], fn ws -> [:h | ws] end))

        x1 == x2 and Map.has_key?(grid.xi, x1) ->
          i = grid.xi[x1]

          inner(grid.ys, min(y1, y2), max(y1, y2))
          |> Enum.reduce(drawn, &Map.update(&2, {i, &1}, [:v], fn ws -> [:v | ws] end))

        true ->
          drawn
      end
    end)
  end

  # The indexes of the coordinates strictly between lo and hi.
  defp inner(cs, lo, hi) do
    for k <- 0..(tuple_size(cs) - 1)//1, elem(cs, k) > lo and elem(cs, k) < hi, do: k
  end

  defp crossing(drawn, i, j, dir) do
    across = if dir in [:left, :right], do: :v, else: :h
    drawn |> Map.get({i, j}, []) |> Enum.count(&(&1 == across))
  end

  ## Simplifying

  defp simplify(points) do
    points
    |> Enum.dedup()
    |> drop_collinear()
  end

  defp drop_collinear([a, b, c | rest]) do
    if collinear?(a, b, c),
      do: drop_collinear([a, c | rest]),
      else: [a | drop_collinear([b, c | rest])]
  end

  defp drop_collinear(points), do: points

  defp collinear?({x1, y1}, {x2, y2}, {x3, y3}),
    do: (x1 == x2 and x2 == x3) or (y1 == y2 and y2 == y3)

  ## Nudging

  defp into_box?(points, boxes) do
    points
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.any?(fn [{x1, y1}, {x2, y2}] ->
      Enum.any?(boxes, fn b ->
        min(x1, x2) < b.x + b.w and max(x1, x2) > b.x and min(y1, y2) < b.y + b.h and
          max(y1, y2) > b.y
      end)
    end)
  end

  # Inner parts of lines (not the first or last, which hold the ports)
  # that run on the same coordinate and overlap, spread apart.
  defp nudge(routes, boxes, spacing, clearance) do
    parts =
      for {key, points} <- Enum.sort(routes),
          n = length(points),
          k <- 1..(n - 3)//1,
          {a, b} = {Enum.at(points, k), Enum.at(points, k + 1)},
          do: part(key, k, a, b, points)

    moves =
      parts
      |> Enum.group_by(& &1.line)
      |> Enum.sort()
      |> Enum.flat_map(fn {line, ps} ->
        spread(line, overlapping(ps), boxes, spacing, clearance)
      end)
      |> Map.new()

    Map.new(routes, fn {key, points} ->
      moved =
        points
        |> Enum.with_index()
        |> Enum.map(fn {{x, y}, i} ->
          before = Map.get(moves, {key, i - 1})
          own = Map.get(moves, {key, i})
          shift(shift({x, y}, before), own)
        end)

      {key, moved}
    end)
  end

  # A part from point k to k + 1: the line it runs on ({:v, x} or
  # {:h, y}), its span, and the order key: where the line comes from and
  # goes to beside it.
  defp part(key, k, {x1, y1}, {x2, y2}, points) do
    {px, py} = Enum.at(points, k - 1)
    {nx, ny} = Enum.at(points, k + 2)

    if x1 == x2 do
      %{key: key, k: k, line: {:v, x1}, lo: min(y1, y2), hi: max(y1, y2), order: {px + nx, key}}
    else
      %{key: key, k: k, line: {:h, y1}, lo: min(x1, x2), hi: max(x1, x2), order: {py + ny, key}}
    end
  end

  # Groups of parts on one line whose spans overlap, as lists.
  defp overlapping(parts) do
    parts
    |> Enum.sort_by(&{&1.lo, &1.hi, &1.key, &1.k})
    |> Enum.reduce([], fn p, groups ->
      case groups do
        [{hi, g} | rest] when p.lo < hi -> [{max(hi, p.hi), [p | g]} | rest]
        _ -> [{p.hi, [p]} | groups]
      end
    end)
    |> Enum.map(&elem(&1, 1))
    |> Enum.filter(&(length(&1) > 1))
  end

  # The moves of the parts of each group: {key, k} => {axis, offset}.
  # They stay the clearance away from the boxes beside them, closer
  # together if need be; only where even that leaves no room do they
  # come closer to the boxes, and where there is no room at all they
  # stay where they are.
  defp spread(line, groups, boxes, spacing, clearance) do
    Enum.flat_map(groups, fn g ->
      n = length(g)
      {axis, at} = line
      lo = g |> Enum.map(& &1.lo) |> Enum.min()
      hi = g |> Enum.map(& &1.hi) |> Enum.max()
      {free_lo, free_hi} = room(axis, at, lo, hi, boxes, clearance)

      g
      |> Enum.sort_by(& &1.order)
      |> moves(axis, at, places(at, n, free_lo, free_hi, spacing, clearance))
    end)
  end

  defp moves(_parts, _axis, _at, nil), do: []

  defp moves(parts, axis, at, {first, step}) do
    parts
    |> Enum.with_index()
    |> Enum.map(fn {p, i} -> {{p.key, p.k}, {axis, first + i * step - at}} end)
  end

  # Where n parts around `at` go, as the first place and the step:
  # within the room less the clearance, else strictly inside the room.
  defp places(at, n, free_lo, free_hi, spacing, clearance) do
    {lo, hi} = {free_lo + clearance, free_hi - clearance}

    cond do
      hi - lo >= 2 * (n - 1) ->
        step = min(spacing, div(hi - lo, max(n - 1, 1)))
        {centre(at, n, step, lo, hi), step}

      div(free_hi - free_lo, n + 1) >= 2 ->
        step = min(spacing, div(free_hi - free_lo, n + 1))
        {centre(at, n, step, free_lo + step, free_hi - step), step}

      true ->
        nil
    end
  end

  # The first of n places a step apart, centred on `at`, within lo..hi.
  defp centre(at, n, step, lo, hi),
    do: (at - div(step * (n - 1), 2)) |> min(hi - step * (n - 1)) |> max(lo)

  # The free room across a line from `lo` to `hi` at `at`: up to the
  # nearest box on either side, counting the boxes that come within the
  # clearance `c` of its ends, so that a part moved near a corner of a
  # box keeps clear of it.
  defp room(:v, x, lo, hi, boxes, c) do
    beside = Enum.filter(boxes, &(&1.y < hi + c and &1.y + &1.h > lo - c))

    left =
      beside |> Enum.map(&(&1.x + &1.w)) |> Enum.filter(&(&1 <= x)) |> Enum.max(fn -> x - 400 end)

    right = beside |> Enum.map(& &1.x) |> Enum.filter(&(&1 >= x)) |> Enum.min(fn -> x + 400 end)
    {left, right}
  end

  defp room(:h, y, lo, hi, boxes, c) do
    beside = Enum.filter(boxes, &(&1.x < hi + c and &1.x + &1.w > lo - c))

    top =
      beside |> Enum.map(&(&1.y + &1.h)) |> Enum.filter(&(&1 <= y)) |> Enum.max(fn -> y - 400 end)

    bottom = beside |> Enum.map(& &1.y) |> Enum.filter(&(&1 >= y)) |> Enum.min(fn -> y + 400 end)
    {top, bottom}
  end

  defp shift(p, nil), do: p
  defp shift({x, y}, {:v, d}), do: {x + d, y}
  defp shift({x, y}, {:h, d}), do: {x, y + d}
end
