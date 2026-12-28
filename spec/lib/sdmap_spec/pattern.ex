# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.Pattern do
  @moduledoc """
  Address patterns and how contracts meet by them, as the data model's
  "Matching contracts" and the technologies `file`, `http` and `kafka` define
  them.

  Some addresses stand for many concrete ones: a folder whose file names
  vary (`/out/orders/{}.csv`), an HTTP path with a wildcard
  (`GET /files/**`). Their canonical syntax keeps apart where a variable
  part comes from, since what it may stand for depends on the technology
  and on the abstraction that wrote it:

    * `{}`: a value that the code computes at run time, or a variable of a
      path template, such as `{id}`;
    * `*` and `?`: wildcards of a glob or a path pattern, such as `*.csv`;
    * `**`: a whole segment that stands for any number of segments,
      including none.

  Each technology defines what they stand for when patterns are matched
  (see `overlap/3`). Two patterns **overlap** if some concrete address
  matches both. That is decided exactly: both are sequences of segments,
  each segment a sequence of characters and wildcards, and the overlap of
  two such sequences is found by walking both at once (a product of two
  finite automata), without a regular expression engine.

  For the technology `file`, paths may also meet by their **suffix**, since
  systems mount the same storage under different paths: see `overlap/3`.
  """

  @typedoc "How two patterns meet: by the whole `pattern`, or by a `suffix` only."
  @type basis :: :pattern | :suffix

  @wildcard "{}"
  @any "**"

  ## File paths

  @doc """
  The canonical pattern of a file path or glob (technology `file`).

    * A `file:` prefix is removed and `\\` becomes `/`.
    * An absolute path starts with `/`, or with a drive letter (in upper
      case) such as `C:/`; a relative path starts with its first segment.
    * Empty segments and `.` segments are removed; `..` stays.
    * A path that names a folder ends with `/`.
    * Within a segment, a variable `{…}` becomes `{}`. A glob keeps `*`
      and `?`; a character class `[…]` becomes `?` (one character) and
      alternatives such as `{csv,txt}` become `*`. Adjacent `{}` become
      one, and so do adjacent `*` (also `**` within other text). A segment
      `**` stays; repeated `**` segments become one.
    * A `${…}` placeholder stays as written.

        iex> SdmapSpec.Pattern.file_path("file:/out//orders/./{orderId}.csv")
        "/out/orders/{}.csv"
        iex> SdmapSpec.Pattern.file_path("in/orders/*_[0-9]?.{csv,txt}")
        "in/orders/*_??.*"
        iex> SdmapSpec.Pattern.file_path("c:\\\\data\\\\**\\\\**\\\\import\\\\")
        "C:/data/**/import/"
        iex> SdmapSpec.Pattern.file_path("${export.dir}/orders/")
        "${export.dir}/orders/"
  """
  @spec file_path(String.t()) :: String.t()
  def file_path(path) when is_binary(path) do
    text = path |> String.replace_prefix("file:", "") |> String.replace("\\", "/")
    {root, rest} = root(text)
    folder? = rest == "" or String.ends_with?(rest, "/")

    segments =
      rest
      |> split_segments()
      |> Enum.reject(&(&1 in ["", "."]))
      |> Enum.map(&file_segment/1)
      |> dedup_any()

    body = Enum.join(segments, "/")

    cond do
      body == "" -> root
      folder? -> root <> body <> "/"
      true -> root <> body
    end
  end

  # `{root, rest}`: "/" or "C:/" for an absolute path, "" for a relative one.
  defp root("/" <> rest), do: {"/", rest}

  defp root(<<letter, ?:, ?/, rest::binary>>) when letter in ?a..?z or letter in ?A..?Z,
    do: {String.upcase(<<letter>>) <> ":/", rest}

  defp root(text), do: {"", text}

  defp file_segment(@any), do: @any
  defp file_segment(segment), do: segment |> replace([]) |> merge_wildcards()

  defp dedup_any(segments) do
    segments
    |> Enum.chunk_by(&(&1 == @any))
    |> Enum.flat_map(fn
      [@any | _] -> [@any]
      other -> other
    end)
  end

  @doc """
  The patterns of all paths that a `file` contract stands for: its address
  if it names a file; for a folder (an address ending with `/`), the
  address followed by each of its file name `patterns`, or by `{}` (any
  file in the folder) if there are none.

      iex> SdmapSpec.Pattern.file_paths("/out/orders/", ["{}.csv", "{}.xml"])
      ["/out/orders/{}.csv", "/out/orders/{}.xml"]
      iex> SdmapSpec.Pattern.file_paths("/out/orders/", [])
      ["/out/orders/{}"]
      iex> SdmapSpec.Pattern.file_paths("/etc/shop/extra.yml", [])
      ["/etc/shop/extra.yml"]
  """
  @spec file_paths(String.t(), [String.t()]) :: [String.t()]
  def file_paths(address, patterns) when is_binary(address) and is_list(patterns) do
    cond do
      not String.ends_with?(address, "/") -> [address]
      patterns == [] -> [address <> @wildcard]
      true -> patterns |> Enum.map(&(address <> &1)) |> Enum.sort() |> Enum.dedup()
    end
  end

  @doc """
  The address patterns that a contract stands for, for matching, from its
  element `attributes` (with the `contract` attribute): for `file`, the
  paths of `file_paths/2` with the folder's `file.patterns`; for `http`
  and `kafka`, its address. A contract of a technology without patterns, or without a
  `contract` attribute, stands for none.

      iex> SdmapSpec.Pattern.contract_paths(%{
      ...>   "contract" => %{"technology" => "file", "address" => "/out/orders/"},
      ...>   "file" => %{"patterns" => ["{}.csv"]}
      ...> })
      ["/out/orders/{}.csv"]
      iex> SdmapSpec.Pattern.contract_paths(%{"contract" => %{"technology" => "http", "address" => "GET /a/{}"}})
      ["GET /a/{}"]
      iex> SdmapSpec.Pattern.contract_paths(%{"contract" => %{"technology" => "amqp", "address" => "orders"}})
      []
  """
  @spec contract_paths(map()) :: [String.t()]
  def contract_paths(
        %{"contract" => %{"technology" => "file", "address" => address}} = attributes
      )
      when is_binary(address) do
    patterns =
      case attributes do
        %{"file" => %{"patterns" => list}} when is_list(list) -> list
        _ -> []
      end

    file_paths(address, patterns)
  end

  def contract_paths(%{"contract" => %{"technology" => technology, "address" => address}})
      when technology in ["http", "kafka"] and is_binary(address),
      do: [address]

  def contract_paths(attributes) when is_map(attributes), do: []

  ## Overlap

  @doc """
  How two canonical addresses of a technology meet, or `nil`.

  For the technologies below, `{}` stands for a value of at least one
  character within one segment, `*` for any text within one segment (also
  none), `?` for exactly one character, and `**` for any number of
  segments. A `${…}` configuration placeholder that cannot be resolved
  counts as `**` when it is a whole segment, and as `*` within other text,
  but a Kafka topic with one meets none.

    * `file`: two paths meet by `:pattern` if both are absolute or both
      are relative and some path matches both. Otherwise they meet by
      `:suffix` if both have the same constant folder segment (no
      wildcard, no placeholder) at the same distance from their end, with
      no `**` from there on, and the segments after it overlap one by one,
      such as `/out/orders/{}.csv` and `/in/orders/{}_{}.csv`.
    * `http`: two addresses meet by `:pattern` if their methods are equal
      (or one is `ANY`) and some path matches both paths.
    * `kafka`: two topics meet by `:pattern` if some name matches both. A
      topic is one segment.
    * Other technologies define no patterns: `nil`.

        iex> SdmapSpec.Pattern.overlap("file", "/data/{}/orders/{}.csv", "/data/**/orders/{}.csv")
        :pattern
        iex> SdmapSpec.Pattern.overlap("file", "/out/orders/{}.csv", "/in/orders/{}.csv")
        :suffix
        iex> SdmapSpec.Pattern.overlap("file", "/out/orders/{}.csv", "/out/orders/{}.xml")
        nil
        iex> SdmapSpec.Pattern.overlap("http", "GET /files/{}/{}", "ANY /files/**")
        :pattern
        iex> SdmapSpec.Pattern.overlap("http", "GET /files/{}", "POST /files/{}")
        nil
        iex> SdmapSpec.Pattern.overlap("kafka", "orders.*", "orders.created")
        :pattern
  """
  @spec overlap(String.t(), String.t(), String.t()) :: basis() | nil
  def overlap("file", a, b) when is_binary(a) and is_binary(b) do
    {root_a, segs_a} = parts("file", a)
    {root_b, segs_b} = parts("file", b)

    cond do
      root_a == root_b and segments_overlap?(segs_a, segs_b) -> :pattern
      suffix?(segs_a, segs_b) -> :suffix
      true -> nil
    end
  end

  def overlap("http", a, b) when is_binary(a) and is_binary(b) do
    with {method_a, segs_a} <- parts("http", a),
         {method_b, segs_b} <- parts("http", b),
         true <- method_a == method_b or "ANY" in [method_a, method_b],
         true <- segments_overlap?(segs_a, segs_b) do
      :pattern
    else
      _ -> nil
    end
  end

  def overlap("kafka", a, b) when is_binary(a) and is_binary(b) do
    with {root, topic_a} <- parts("kafka", a),
         {^root, topic_b} <- parts("kafka", b),
         true <- segments_overlap?(topic_a, topic_b) do
      :pattern
    else
      _ -> nil
    end
  end

  def overlap(technology, a, b) when is_binary(technology) and is_binary(a) and is_binary(b),
    do: nil

  @doc """
  The strongest way in which any of the addresses `as` meets any of `bs`
  (`:pattern` before `:suffix`), or `nil`; see `overlap/3`.

      iex> SdmapSpec.Pattern.best_overlap("file", ["/out/orders/{}.csv"], ["/in/x/{}.csv", "/out/orders/{}"])
      :pattern
  """
  @spec best_overlap(String.t(), [String.t()], [String.t()]) :: basis() | nil
  def best_overlap(technology, as, bs) when is_list(as) and is_list(bs) do
    found = for a <- as, b <- bs, basis = overlap(technology, a, b), into: MapSet.new(), do: basis

    cond do
      MapSet.member?(found, :pattern) -> :pattern
      MapSet.member?(found, :suffix) -> :suffix
      true -> nil
    end
  end

  @doc """
  Whether every concrete address that matches `address` also matches
  `pattern` (technology `http`): their methods are equal or the pattern's
  is `ANY`, and each path of `address` is a path of `pattern`, as far as
  that can be shown segment by segment. A `**` of the pattern covers any
  number of segments, a segment that is only `*` or `{}` covers any one
  segment, and another segment covers a segment without wildcards that
  it matches, or the same segment. It is conservative: `false` where it
  cannot show it, such as for `/{}.csv` against `/*.csv` with a variable
  file name. Other technologies: `false`.

      iex> SdmapSpec.Pattern.covers?("http", "ANY /api/**", "GET /api/orders/{}")
      true
      iex> SdmapSpec.Pattern.covers?("http", "ANY /api/*", "GET /api/orders/{}")
      false
      iex> SdmapSpec.Pattern.covers?("http", "ANY /admin/**", "GET /{}")
      false
      iex> SdmapSpec.Pattern.covers?("http", "ANY /**/*.do", "POST /orders/save.do")
      true
  """
  @spec covers?(String.t(), String.t(), String.t()) :: boolean()
  def covers?("http", pattern, address) when is_binary(pattern) and is_binary(address) do
    with [method_p, path_p] <- String.split(pattern, " ", parts: 2),
         [method_a, path_a] <- String.split(address, " ", parts: 2),
         true <- method_p == method_a or method_p == "ANY" do
      covers_segments?(path_segments(path_p), path_segments(path_a))
    else
      _ -> false
    end
  end

  def covers?(technology, pattern, address)
      when is_binary(technology) and is_binary(pattern) and is_binary(address),
      do: false

  @doc """
  Whether the constant path segments of each of two `http` contracts fit
  the types of the path variables of the other, from their element
  `attributes`: `http.variables`, a list of `%{"name", "type"}` in the
  order of the `{}` of the contract's address. A segment that is only
  `{}` and has the type `integer`, `number`, `boolean` or `uuid` takes
  only constant segments of that form, as a framework converts them; for
  example, `new` does not fit an `integer`. Everything else fits: other
  types, segments with wildcards or placeholders, variables within other
  text, paths of different length or with `**`, and contracts without
  `variables`.

      iex> typed = %{
      ...>   "contract" => %{"technology" => "http", "address" => "GET /owners/{}"},
      ...>   "http" => %{"variables" => [%{"name" => "ownerId", "type" => "integer"}]}
      ...> }
      iex> request = fn path -> %{"contract" => %{"technology" => "http", "address" => "GET " <> path}} end
      iex> SdmapSpec.Pattern.variables_fit?(request.("/owners/new"), typed)
      false
      iex> SdmapSpec.Pattern.variables_fit?(typed, request.("/owners/7"))
      true
      iex> SdmapSpec.Pattern.variables_fit?(request.("/owners/{}"), typed)
      true
  """
  @spec variables_fit?(map(), map()) :: boolean()
  def variables_fit?(a, b) when is_map(a) and is_map(b), do: fit?(a, b) and fit?(b, a)

  defp fit?(
         %{
           "contract" => %{"technology" => "http", "address" => typed},
           "http" => %{"variables" => [_ | _] = variables}
         },
         %{"contract" => %{"technology" => "http", "address" => other}}
       ) do
    with [_, typed_path] <- String.split(typed, " ", parts: 2),
         [_, other_path] <- String.split(other, " ", parts: 2),
         ts = segments(typed_path),
         os = segments(other_path),
         true <- length(ts) == length(os) and @any not in ts and @any not in os do
      ts
      |> Enum.zip(os)
      |> Enum.map_reduce(variables, fn {t, o}, left ->
        {here, rest} = Enum.split(left, length(String.split(t, "{}")) - 1)
        {t != "{}" or (match?([_], here) and value_fits?(hd(here), o)), rest}
      end)
      |> elem(0)
      |> Enum.all?()
    else
      _ -> true
    end
  end

  defp fit?(_a, _b), do: true

  defp segments(path), do: path |> split_segments() |> Enum.reject(&(&1 == ""))

  defp value_fits?(%{"type" => type}, value) do
    case typed(type) do
      nil -> true
      form -> String.contains?(value, ["{", "*", "?", "$"]) or Regex.match?(form, value)
    end
  end

  defp value_fits?(_variable, _value), do: true

  # The constant values that a framework converts to the type.
  defp typed("integer"), do: ~r/\A[-+]?[0-9]+\z/
  defp typed("number"), do: ~r/\A[-+]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][-+]?[0-9]+)?\z/
  defp typed("boolean"), do: ~r/\A(true|false|on|off|yes|no|1|0)\z/i
  defp typed("uuid"), do: ~r/\A[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}\z/i
  defp typed(_type), do: nil

  defp covers_segments?([], []), do: true
  defp covers_segments?([:any | rest] = p, a), do: covers_segments?(rest, a) or covers_any?(p, a)
  defp covers_segments?(_p, [:any | _]), do: false
  defp covers_segments?([x | p], [y | a]), do: covers_segment?(x, y) and covers_segments?(p, a)
  defp covers_segments?(_p, _a), do: false

  # `**` takes the next segment of the address, whatever it is.
  defp covers_any?(p, [_ | a]), do: covers_segments?(p, a)
  defp covers_any?(_p, []), do: false

  defp covers_segment?([:star], _segment), do: true
  defp covers_segment?([:one, :star], _segment), do: true
  defp covers_segment?(same, same), do: true

  defp covers_segment?(pattern, segment),
    do: Enum.all?(segment, &is_integer/1) and segment_overlap?(pattern, segment)

  # What `SdmapSpec.PatternPairs` compares of an address, as `{root,
  # segments}`: addresses meet by `:pattern` only below the same root,
  # which is the method for `http`, whether the path is absolute for
  # `file`, and `:topic` for `kafka`. Each segment is `:any` (for `**` or a whole placeholder) or a
  # list of characters, `:one` (exactly one character) and `:star` (any
  # text, also none). `nil` for an address without patterns.
  @doc false
  @spec parts(String.t(), String.t()) ::
          {String.t() | :absolute | :relative | :topic, [:any | [char() | :one | :star]]} | nil
  def parts("file", address) do
    {root, rest} = root(address)
    {if(root == "", do: :relative, else: :absolute), path_segments(rest)}
  end

  def parts("http", address) do
    case String.split(address, " ", parts: 2) do
      [method, path] -> {method, path_segments(path)}
      _ -> nil
    end
  end

  def parts("kafka", topic),
    do: if(String.contains?(topic, "${"), do: nil, else: {:topic, [chars(topic, [])]})

  def parts(_technology, _address), do: nil

  defp path_segments(path),
    do: path |> split_segments() |> Enum.reject(&(&1 == "")) |> Enum.map(&match_segment/1)

  defp match_segment(@any), do: :any

  defp match_segment(segment) do
    if placeholder_only?(segment), do: :any, else: chars(segment, [])
  end

  defp placeholder_only?("${" <> _ = segment) do
    case take_placeholder(segment) do
      {_placeholder, ""} -> true
      _ -> false
    end
  end

  defp placeholder_only?(_segment), do: false

  # Characters and wildcards within one segment: `{}` is a value of at
  # least one character (`:one`, `:star`), `*` and a `${…}` within other
  # text any text (`:star`), `?` exactly one character (`:one`).
  defp chars(<<>>, acc), do: Enum.reverse(acc)

  defp chars("${" <> _ = text, acc) do
    {_placeholder, rest} = take_placeholder(text)
    chars(rest, push_star(acc))
  end

  defp chars("{" <> rest, acc), do: chars(skip_braces(rest, 1), push_star([:one | acc]))
  defp chars("*" <> rest, acc), do: chars(rest, push_star(acc))
  defp chars("?" <> rest, acc), do: chars(rest, [:one | acc])
  defp chars(<<c::utf8, rest::binary>>, acc), do: chars(rest, [c | acc])
  defp chars(<<b, rest::binary>>, acc), do: chars(rest, [b | acc])

  defp push_star([:star | _] = acc), do: acc
  defp push_star(acc), do: [:star | acc]

  # Whether two sequences overlap, with `wild?` saying which items stand
  # for any number of items and `same?` whether two other items can match
  # the same thing.
  defp segments_overlap?(a, b) do
    walk(List.to_tuple(a), List.to_tuple(b), &(&1 == :any), &segment_overlap?/2)
  end

  defp segment_overlap?(a, b) do
    walk(List.to_tuple(a), List.to_tuple(b), &(&1 == :star), &same_char?/2)
  end

  defp same_char?(x, y), do: x == y or x == :one or y == :one

  defp walk(a, b, wild?, same?) do
    {result, _memo} = step(0, 0, {a, b, wild?, same?}, %{})
    result
  end

  defp step(i, j, {a, b, _, _} = ctx, memo) do
    case memo do
      %{{^i, ^j} => result} ->
        {result, memo}

      _ ->
        {result, memo} = decide(i, j, tuple_size(a), tuple_size(b), ctx, memo)
        {result, Map.put(memo, {i, j}, result)}
    end
  end

  defp decide(i, j, la, lb, _ctx, memo) when i == la and j == lb, do: {true, memo}

  defp decide(i, j, la, lb, {a, b, wild?, same?} = ctx, memo) do
    x = item(a, i, la)
    y = item(b, j, lb)

    cond do
      x != :end and wild?.(x) -> wild(ctx, memo, {i + 1, j}, {i, j + 1}, j < lb)
      y != :end and wild?.(y) -> wild(ctx, memo, {i, j + 1}, {i + 1, j}, i < la)
      x != :end and y != :end and same?.(x, y) -> step(i + 1, j + 1, ctx, memo)
      true -> {false, memo}
    end
  end

  defp item(items, index, size) when index < size, do: elem(items, index)
  defp item(_items, _index, _size), do: :end

  # A wildcard stands for nothing (`skip`), or takes the other side's next
  # item (`take`), if there is one.
  defp wild(ctx, memo, {si, sj}, {ti, tj}, take?) do
    either(memo, fn m -> step(si, sj, ctx, m) end, fn m ->
      if take?, do: step(ti, tj, ctx, m), else: {false, m}
    end)
  end

  defp either(memo, first, second) do
    case first.(memo) do
      {true, memo} -> {true, memo}
      {false, memo} -> second.(memo)
    end
  end

  # The suffix rule of `overlap/3` for `file`.
  defp suffix?(a, b) do
    ra = Enum.reverse(a)
    rb = Enum.reverse(b)

    ra
    |> Enum.zip(rb)
    |> Enum.with_index()
    |> Enum.reduce_while(false, fn {{x, y}, distance}, false ->
      cond do
        x == :any or y == :any -> {:halt, false}
        distance > 0 and constant?(x) and x == y -> {:halt, true}
        segment_overlap?(x, y) -> {:cont, false}
        true -> {:halt, false}
      end
    end)
  end

  defp constant?(segment), do: segment != [] and Enum.all?(segment, &is_integer/1)

  ## Shared helpers

  # Splits at `/`, but not inside `{…}` or `${…}`.
  defp split_segments(text), do: split(text, 0, [], [])

  defp split(<<>>, _depth, current, acc),
    do: Enum.reverse([current |> Enum.reverse() |> IO.iodata_to_binary() | acc])

  defp split("/" <> rest, 0, current, acc),
    do: split(rest, 0, [], [current |> Enum.reverse() |> IO.iodata_to_binary() | acc])

  defp split("{" <> rest, depth, current, acc), do: split(rest, depth + 1, ["{" | current], acc)

  defp split("}" <> rest, depth, current, acc) when depth > 0,
    do: split(rest, depth - 1, ["}" | current], acc)

  defp split(<<c::utf8, rest::binary>>, depth, current, acc),
    do: split(rest, depth, [<<c::utf8>> | current], acc)

  defp split(<<b, rest::binary>>, depth, current, acc),
    do: split(rest, depth, [<<b>> | current], acc)

  # Writes variables `{…}` as `{}`, alternatives `{a,b}` as `*` and
  # character classes `[…]` as `?`; keeps `${…}`.
  defp replace(<<>>, acc), do: acc |> Enum.reverse() |> IO.iodata_to_binary()

  defp replace("${" <> _ = text, acc) do
    {placeholder, rest} = take_placeholder(text)
    replace(rest, [placeholder | acc])
  end

  defp replace("{" <> rest, acc) do
    after_braces = skip_braces(rest, 1)
    inner = binary_part(rest, 0, byte_size(rest) - byte_size(after_braces))
    replace(after_braces, [if(String.contains?(inner, ","), do: "*", else: @wildcard) | acc])
  end

  defp replace("[" <> rest, acc), do: replace(skip_class(rest), ["?" | acc])
  defp replace(<<c::utf8, rest::binary>>, acc), do: replace(rest, [<<c::utf8>> | acc])
  defp replace(<<b, rest::binary>>, acc), do: replace(rest, [<<b>> | acc])

  defp merge_wildcards(segment) do
    merged =
      segment |> String.replace(@wildcard <> @wildcard, @wildcard) |> String.replace("**", "*")

    if merged == segment, do: segment, else: merge_wildcards(merged)
  end

  # `{"${…}", rest}`, with balanced braces; an unclosed one runs to the end.
  defp take_placeholder("${" <> rest) do
    after_braces = skip_braces(rest, 1)
    size = byte_size(rest) - byte_size(after_braces)
    {"${" <> binary_part(rest, 0, size), after_braces}
  end

  defp skip_braces(<<>>, _depth), do: <<>>
  defp skip_braces("}" <> rest, 1), do: rest
  defp skip_braces("}" <> rest, depth), do: skip_braces(rest, depth - 1)
  defp skip_braces("{" <> rest, depth), do: skip_braces(rest, depth + 1)
  defp skip_braces(<<_, rest::binary>>, depth), do: skip_braces(rest, depth)

  defp skip_class(<<>>), do: <<>>
  defp skip_class("]" <> rest), do: rest
  defp skip_class(<<_, rest::binary>>), do: skip_class(rest)
end
