# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Index.Files do
  @moduledoc """
  An `SdmapCore.Query.Index` kept in files, so that a question reads only
  the rows it needs instead of the whole map (see `SdmapCore.QueryStore`).

  One index is a folder with these files:

      values.bin  per row `{key, value}` in the external term format
                  (`:deterministic`), one after the other, in the order of
                  their slots in hash.bin; the key is in it, so that a row
                  read is known to be the one asked for
      hash.bin    the hash table of the rows: per slot 16 bytes, the check
                  of the row's encoded key (32 bits), whether the row is in
                  the values.bin of the whole map's index (1 bit), its offset
                  there or in its own values.bin (63 bits) and its size (32
                  bits), unsigned and big-endian, or zeros if the slot is
                  empty
      ids.bin     the ids of all elements, sorted, 64 bytes each
      search.bin  the lowercase keys and names, as in the index in memory
      starts.bin  per element of the search, its offset in search.bin (64 bits)
      infos.bin   per element of the search `{id, key, type, lowercase key,
                  lowercase name}`, in the external term format
      infos.idx   per element of the search: offset and size in infos.bin

  A row is found through the hash table: its slot is the first bits of the
  `:erlang.phash2/2` of the encoded key, or the next free one (linear
  probing). The table has at least twice as many slots as rows, a power of
  two. A lookup reads the slot and, if the check matches, the row: mostly two
  reads with `:file.pread/3`. Both hashes are portable, the rows are encoded
  with `:deterministic` and sorted by hash and check, and the slots are
  filled in this order, so the same rows give the same bytes.

  What stands in several places is stored once (see `write/5`). Most rows of
  a view are those of the whole map, and the index of a view refers to them.
  The rows of an element that pick some of its links, in an order of their
  own (such as `calls`), hold their places among its links (`out` or `in`).
  An element or link is a tuple without the names of its fields and without
  the id that the key has.

  The files are SDMap's own, but they are read as untrusted data: each
  offset is checked against the size of its file, each term is decoded
  with `:safe` and must have the form its row has. A file that breaks this
  raises `SdmapCore.Query.Index.Files.Invalid`, which the caller turns into
  a reported error; nothing is loaded as code and no atoms are created.
  """

  alias SdmapCore.Query.Aspects
  alias SdmapSdk.{Element, Link}

  defmodule Invalid do
    @moduledoc "An index file that is not what `SdmapCore.Query.Index.Files.write/5` wrote."
    defexception [:message]
  end

  @enforce_keys [:dir, :fds, :sizes, :slots, :ids]
  defstruct @enforce_keys

  @typedoc """
  An open index: its folder, the open files (or their content, see
  `open/3`), their sizes and the numbers of slots and ids. `:whole` is the
  values.bin of the whole map's index, for that of a view.
  """
  @type t :: %__MODULE__{
          dir: Path.t(),
          fds: %{atom() => :file.io_device() | binary()},
          sizes: %{atom() => non_neg_integer()},
          slots: pos_integer(),
          ids: non_neg_integer()
        }

  @files ~w(values hash ids search starts infos)a
  @slot 16
  @id 64

  # The bit of an offset that says that the row is in the whole map's index.
  @in_whole Bitwise.bsl(1, 63)

  # The rows that pick links of an element, and the row with these links.
  @picked %{steps: :out, calls: :out, uses: :out, offered: :in, intercepted: :in}

  defp file_name(:infos_idx), do: "infos.idx"
  defp file_name(name), do: "#{name}.bin"

  @typedoc """
  The rows of a written index, in the order of their hashes: of each its
  hash, check, offset, size and SHA-256. For an element as the map has it, that is the one
  of its key alone: the index of a view need not encode such a row to know that that of the
  whole map has the same.
  """
  @type written :: binary()

  @doc """
  Writes the rows, the ids and the search of an index (see
  `SdmapCore.Query.Index.rows/2`) into the folder `dir`, which must exist. `elements`
  are those of the map, by their ids.
  For the index of a view, `whole` gives what writing that of the whole map
  returned: rows that are there are not written again.
  """
  @spec write(
          Path.t(),
          [{term(), term()}],
          tuple(),
          {binary(), tuple(), tuple()},
          %{String.t() => Element.t()},
          (-> written()) | nil
        ) :: {:ok, written()} | {:error, File.posix()}
  def write(dir, rows, ids, {blob, starts, infos}, elements, whole \\ nil) do
    encoded_infos = infos |> Tuple.to_list() |> Enum.map(&encode/1)

    {infos_idx, _} =
      Enum.map_reduce(encoded_infos, 0, fn info, off ->
        {<<off::64, byte_size(info)::32>>, off + byte_size(info)}
      end)

    files = [
      ids: ids |> Tuple.to_list() |> Enum.map(&id_bytes/1),
      search: blob,
      starts: starts |> Tuple.to_list() |> Enum.map(&<<&1::64>>),
      infos: encoded_infos,
      infos_idx: infos_idx
    ]

    # The rows last: they take long, and nothing else is needed then.
    failed = Enum.find_value(files, fn {name, data} -> failure(dir, name, data) end)
    failed || write_rows(dir, rows, elements, whole)
  end

  defp failure(dir, name, data),
    do: with(:ok <- File.write(Path.join(dir, file_name(name)), data), do: nil)

  # The rows are encoded as they are written, a part at a time: all of them
  # encoded are several times as large as the map.
  defp write_rows(dir, rows, elements, whole) do
    links =
      for {{kind, _id} = key, links} when kind in [:out, :in] <- rows, into: %{}, do: {key, links}

    rows =
      rows
      |> Enum.map(fn {key, value} ->
        k = encode(key)
        {hash(k), check(k), {key, pack(key, value, links)}, as_it_is?(key, value, elements)}
      end)
      |> Enum.sort()

    # Lets go of what the rows were made from, which is larger than they are, before
    # the long steps, which leave it where it is.
    :erlang.garbage_collect()
    values = Path.join(dir, file_name(:values))

    with {:ok, written, shared} <- write_values(values, rows, whole),
         table = written |> entries() |> :lists.merge(shared) |> slots(),
         :ok <- File.write(Path.join(dir, file_name(:hash)), table),
         do: {:ok, written}
  end

  # Writes the values: what `written/0` says of them, and the entries of those that
  # the index of the whole map has. A view first writes all of its rows beside
  # them, so that it need not hold them while it waits for that index, except for
  # the elements as the map has them, which it does not encode.
  defp write_values(path, rows, nil) do
    with {:ok, written} <- to_file(path, &append(&1, rows, 0)), do: {:ok, written, []}
  end

  defp write_values(path, rows, whole) do
    all = path <> ".all"
    {as_they_are, rows} = Enum.split_with(rows, &elem(&1, 3))

    with {:ok, written} <- to_file(all, &append(&1, rows, 0)),
         true = :erlang.garbage_collect(),
         whole = whole.(),
         {own, shared} = shared(written, whole, [], []),
         {others, as_there} = as_they_are |> unwritten() |> shared(whole, [], []),
         {:ok, others} <- add(all, as_they_are, others),
         own = :lists.merge(own, others),
         shared = :lists.merge(shared, as_there),
         {:ok, file} <- :file.open(all, [:read, :raw, :binary]) do
      copied = to_file(path, &copy(file, own, &1))
      :ok = :file.close(file)
      with {:ok, own} <- copied, :ok <- File.rm(all), do: {:ok, own, shared}
    end
  end

  # As `written/0`, of elements as the map has them.
  defp unwritten(rows) do
    for {hash, check, {key, _value}, true} <- rows,
        into: <<>>,
        do: <<hash::32, check::32, 0::96, sha256(encode(key))::binary>>
  end

  # Writes those of the elements behind the rows that the index of the whole map has
  # otherwise, such as one whose calls stand apart there.
  defp add(_path, _rows, []), do: {:ok, []}

  defp add(path, rows, others) do
    others = MapSet.new(others, &binary_part(&1, 20, 32))
    rows = Enum.filter(rows, fn {_, _, {key, _}, _} -> sha256(encode(key)) in others end)
    offset = File.stat!(path).size

    with {:ok, written} <- to_file(path, &append(&1, rows, offset), [:append]),
         do: {:ok, for(<<row::binary-52 <- written>>, do: row)}
  end

  defp to_file(path, write, how \\ [:write]) do
    with {:ok, file} <- :file.open(path, [:raw | how]) do
      result = write.(file)
      with :ok <- :file.close(file), do: result
    end
  end

  # Of all rows of a view, as they are written, those that the index of the whole map
  # does not have, and the entries of the others.
  defp shared(
         <<h::64, _::binary-44, _::binary>> = all,
         <<w::64, _::binary-44, whole::binary>>,
         own,
         shared
       )
       when w < h,
       do: shared(all, whole, own, shared)

  defp shared(<<row::binary-52, all::binary>>, whole, own, shared) do
    <<hash::32, check::32, _offset::64, _size::32, sha256::binary>> = row

    case whole do
      <<^hash::32, ^check::32, offset::64, size::32, ^sha256::binary-32, _::binary>> ->
        shared(all, whole, own, [{hash, check, @in_whole + offset, size} | shared])

      _ ->
        shared(all, whole, [row | own], shared)
    end
  end

  defp shared(<<>>, _whole, own, shared), do: {Enum.reverse(own), Enum.reverse(shared)}

  # Copies these rows of the file `from`.
  defp copy(from, rows, to) do
    in_parts(rows, 0, to, &:file.pread(from, &1), fn row, offset ->
      <<found::binary-8, at::64, size::32, sha256::binary>> = row
      {{{at, size}, <<found::binary, offset::64, size::32, sha256::binary>>}, offset + size}
    end)
  end

  # Writes the rows at the end of the file, which is at `offset`.
  defp append(file, rows, offset) do
    in_parts(rows, offset, file, &{:ok, &1}, fn {hash, check, {key, _} = row, as_it_is?},
                                                offset ->
      data = encode(row)
      size = byte_size(data)
      sha256 = sha256(if as_it_is?, do: encode(key), else: data)
      {{data, <<hash::32, check::32, offset::64, size::32, sha256::binary>>}, offset + size}
    end)
  end

  # Writes the rows to a file and gives what `written/0` says of them, as one
  # binary: a list of it is as large as the rows. `entry` gives of a row what `data`
  # makes its bytes from, and its part of the result.
  defp in_parts(rows, offset, file, data, entry) do
    rows
    |> Stream.chunk_every(1000)
    |> Enum.reduce_while({:ok, [], offset}, fn rows, {:ok, written, offset} ->
      {entries, offset} = Enum.map_reduce(rows, offset, entry)
      {found, entries} = Enum.unzip(entries)
      result = with {:ok, data} <- data.(found), do: :file.write(file, data)
      written = [written, IO.iodata_to_binary(entries)]

      # A process with much on its heap lets hundreds of megabytes of binaries
      # gather before it frees them by itself.
      :erlang.garbage_collect(self(), type: :minor)
      if result == :ok, do: {:cont, {:ok, written, offset}}, else: {:halt, result}
    end)
    |> then(&with {:ok, written, _size} <- &1, do: {:ok, IO.iodata_to_binary(written)})
  end

  # Whether a row has an element of the map (`elements`, by their ids) as it is there. That
  # takes no time where it is the same term, as in a view that changes nothing of it.
  defp as_it_is?({:e, id}, element, elements), do: element === elements[id]

  defp as_it_is?({:brief, id}, element, elements),
    do: is_map_key(elements, id) and element === brief(elements[id])

  defp as_it_is?(_key, _value, _elements), do: false

  @doc "The element with an empty control flow, if it has one."
  @spec brief(Element.t()) :: Element.t()
  def brief(%Element{attributes: %{"control_flow" => %{}} = a} = element),
    do: %{element | attributes: %{a | "control_flow" => %{}}}

  def brief(element), do: element

  # What a row in the values is found by, of all written ones.
  defp entries(written) do
    for <<hash::32, check::32, offset::64, size::32, _sha256::binary-32 <- written>>,
      do: {hash, check, offset, size}
  end

  ## Rows in files

  # What a row holds in the files: see the module's documentation.
  defp pack({kind, _id}, %Element{} = e, _links) when kind in [:e, :brief],
    do: {e.type, e.key, e.name, e.source, e.parent, e.layers, e.attributes}

  defp pack({:out, _id}, links, _links), do: Enum.map(links, &{&1.type, &1.to, &1.attributes})
  defp pack({:in, _id}, links, _links), do: Enum.map(links, &{&1.type, &1.from, &1.attributes})

  defp pack({kind, id}, picked, links) when is_map_key(@picked, kind) do
    places =
      links
      |> Map.get({@picked[kind], id}, [])
      |> Enum.with_index()
      |> Map.new(fn {l, i} -> {{l.type, l.from, l.to}, {l, i}} end)

    for l <- picked, do: place(l, places[{l.type, l.from, l.to}])
  end

  defp pack(_key, value, _links), do: value

  defp place(link, nil), do: link
  defp place(link, {link, i}), do: i
  defp place(link, {out, i}), do: if(Aspects.conditional(out) == link, do: -i - 1, else: link)

  defp unpack(_files, {kind, id}, {type, key, name, source, parent, layers, attributes})
       when kind in [:e, :brief] do
    %Element{
      id: id,
      type: type,
      key: key,
      name: name,
      source: source,
      parent: parent,
      layers: layers,
      attributes: attributes
    }
  end

  defp unpack(_files, {:out, id}, links) when is_list(links) do
    for {type, to, attributes} <- links,
        do: %Link{type: type, from: id, to: to, attributes: attributes}
  end

  defp unpack(_files, {:in, id}, links) when is_list(links) do
    for {type, from, attributes} <- links,
        do: %Link{type: type, from: from, to: id, attributes: attributes}
  end

  defp unpack(files, {kind, id}, picked) when is_map_key(@picked, kind) and is_list(picked) do
    if Enum.any?(picked, &is_integer/1) do
      links = files |> lookup({@picked[kind], id}, []) |> List.to_tuple()
      Enum.map(picked, &link_at(links, &1))
    else
      picked
    end
  end

  defp unpack(_files, _key, value), do: value

  defp link_at(_links, %Link{} = link), do: link

  # Below 0: one that the code follows only under a condition.
  defp link_at(links, place) when is_integer(place) and place < 0,
    do: links |> link_at(-place - 1) |> Aspects.conditional()

  defp link_at(links, place) when place in 0..(tuple_size(links) - 1)//1, do: elem(links, place)

  defp link_at(_links, _place), do: invalid("a place past the links of an element")

  defp encode(term), do: :erlang.term_to_binary(term, [:deterministic])
  defp sha256(data), do: :crypto.hash(:sha256, data)

  # The hash table of the rows. They come in the order of their
  # hashes, so the next free slot is the one after the row before or a later
  # one, and the table is written from its start to its end. What finds no
  # slot before the end takes the free ones from the start on.
  defp slots(rows) do
    count = slot_count(length(rows))

    {table, next, over} =
      Enum.reduce(rows, {[], 0, []}, fn {hash, check, offset, size}, {table, next, over} ->
        entry = <<check::32, offset::64, size::32>>
        slot = max(slot(hash, count), next)

        if slot < count,
          do: {[entry, empty(slot - next) | table], slot + 1, over},
          else: {table, next, [entry | over]}
      end)

    fill(Enum.reverse([empty(count - next) | table]), Enum.reverse(over))
  end

  defp empty(slots), do: :binary.copy(<<0::128>>, slots)

  defp fill(table, []), do: table
  defp fill([<<>> | table], over), do: fill(table, over)

  defp fill([<<0::128, free::binary>> | table], [entry | over]),
    do: [entry | fill([free | table], over)]

  defp fill([taken | table], over), do: [taken | fill(table, over)]

  defp slot_count(rows), do: Integer.pow(2, max(1, ceil(:math.log2(max(rows, 1) * 2))))

  defp hash(k), do: :erlang.phash2(k, 0x100000000)

  # The first bits of a hash, so that the order of the hashes is that of the
  # slots in a table of any size.
  defp slot(hash, count), do: div(hash * count, 0x100000000)

  # A second hash of an encoded key, so that a slot of another key is
  # mostly passed without reading its row.
  defp check(k), do: :erlang.phash2([k], 0x100000000)

  # Ids are 64 hexadecimal digits; anything else cannot be in a map.
  defp id_bytes(id) when byte_size(id) == @id, do: id

  @doc """
  Opens the index in `dir`. `sizes` are the sizes the files must have, by
  file name, as the store's manifest records them. Option `memory`: the
  content of the files is read into memory, so that any process may read
  the index, not only the one that opened it, without reading the files
  again. Option `whole`: the open index of the whole map, for that of a view.
  """
  @spec open(Path.t(), %{String.t() => non_neg_integer()}, keyword()) ::
          {:ok, t()} | {:error, String.t()}
  def open(dir, sizes, opts \\ []) do
    names = [:infos_idx | @files]

    opened =
      Enum.reduce_while(names, {:ok, %{}, %{}}, fn name, {:ok, fds, got} ->
        path = Path.join(dir, file_name(name))

        with {:ok, %File.Stat{size: size, type: :regular}} <- File.lstat(path),
             true <- Map.get(sizes, file_name(name)) == size,
             {:ok, fd} <- open_file(path, size, opts[:memory]) do
          {:cont, {:ok, Map.put(fds, name, fd), Map.put(got, name, size)}}
        else
          _ ->
            close_all(fds)
            {:halt, {:error, "#{file_name(name)} is missing or has another size"}}
        end
      end)

    with {:ok, fds, sizes} <- opened do
      whole = opts[:whole] || %{fds: %{}, sizes: %{}}

      if rem(sizes.hash, @slot) == 0 and power_of_two?(div(sizes.hash, @slot)) and
           rem(sizes.ids, @id) == 0 and
           rem(sizes.starts, 8) == 0 and sizes.infos_idx == div(sizes.starts, 8) * 12 do
        {:ok,
         %__MODULE__{
           dir: dir,
           fds: Map.put(fds, :whole, whole.fds[:values]),
           sizes: Map.put(sizes, :whole, whole.sizes[:values] || 0),
           slots: div(sizes.hash, @slot),
           ids: div(sizes.ids, @id)
         }}
      else
        close_all(fds)
        {:error, "the files of the index do not fit together"}
      end
    end
  end

  defp open_file(path, size, true) do
    case File.read(path) do
      {:ok, data} when byte_size(data) == size -> {:ok, data}
      _ -> :error
    end
  end

  defp open_file(path, _size, _memory), do: :file.open(path, [:read, :raw, :binary])

  @doc "Closes the files of the index."
  @spec close(t()) :: :ok
  def close(%__MODULE__{fds: fds}), do: fds |> Map.delete(:whole) |> close_all()

  defp close_all(fds) do
    for {_name, fd} <- fds, not is_binary(fd), do: :file.close(fd)
    :ok
  end

  @doc "The value of the row `key`, or `default`."
  @spec lookup(t(), term(), term()) :: term()
  def lookup(files, key, default) do
    k = encode(key)
    probe(files, key, slot(hash(k), files.slots), check(k), files.slots, default)
  end

  # The value of the row at `offset` of `values`, its own ones or the
  # whole map's, if it is the row of `key`.
  defp row(files, key, values, offset, size) do
    case files |> read(values, offset, size) |> decode() do
      {^key, value} ->
        value = unpack(files, key, value)
        if valid?(key, value), do: {:ok, value}, else: invalid("a row of another form")

      {_other, _value} ->
        :other

      _ ->
        invalid("a row of another form")
    end
  end

  defp power_of_two?(n), do: n >= 2 and Bitwise.band(n, n - 1) == 0

  # Linear probing from `slot`, over at most `left` slots: an empty slot
  # ends it; a slot with the key's check is read, and holds the key or not.
  defp probe(_files, _key, _slot, _check, 0, default), do: default

  defp probe(files, key, slot, check, left, default) do
    case read(files, :hash, slot * @slot, @slot) do
      <<_::32, _::64, 0::32>> ->
        default

      <<^check::32, whole::1, offset::63, size::32>> ->
        case row(files, key, values(whole), offset, size) do
          {:ok, value} -> value
          :other -> probe(files, key, rem(slot + 1, files.slots), check, left - 1, default)
        end

      <<_::32, whole::1, offset::63, size::32>> ->
        if offset + size > files.sizes[values(whole)],
          do: invalid("a slot past the end of the rows")

        probe(files, key, rem(slot + 1, files.slots), check, left - 1, default)
    end
  end

  defp values(0), do: :values
  defp values(1), do: :whole

  @doc "The number of elements."
  @spec id_count(t()) :: non_neg_integer()
  def id_count(files), do: files.ids

  @doc "The id at position `i` of the sorted ids."
  @spec id_at(t(), non_neg_integer()) :: String.t()
  def id_at(files, i), do: read(files, :ids, i * @id, @id)

  @doc "The search binary, the offsets where each element's part starts, and the number of elements."
  @spec search(t()) :: {binary(), tuple()}
  def search(files) do
    blob = read(files, :search, 0, files.sizes.search)
    starts = for <<s::64 <- read(files, :starts, 0, files.sizes.starts)>>, do: s
    {blob, List.to_tuple(starts)}
  end

  @doc "The search info of element `i` of the search."
  @spec info(t(), non_neg_integer()) :: tuple()
  def info(files, i) do
    <<off::64, size::32>> = read(files, :infos_idx, i * 12, 12)

    case decode(read(files, :infos, off, size)) do
      {id, key, type, lk, ln} = info
      when is_binary(id) and is_binary(key) and is_binary(type) and is_binary(lk) and
             is_binary(ln) ->
        info

      _ ->
        invalid("a search entry of another form")
    end
  end

  @doc "The number of elements in the search."
  @spec info_count(t()) :: non_neg_integer()
  def info_count(files), do: div(files.sizes.starts, 8)

  @doc """
  The index with the hash table and the ids in memory, for a question that
  reads many rows: finding one takes many short reads of these two.
  """
  @spec found_faster(t()) :: t()
  def found_faster(files) do
    whole = for name <- [:hash, :ids], do: {name, read(files, name, 0, files.sizes[name])}
    %{files | fds: Enum.into(whole, files.fds)}
  end

  defp read(files, name, offset, size) do
    if offset + size > Map.fetch!(files.sizes, name), do: invalid("an offset past the end")

    case Map.fetch!(files.fds, name) do
      data when is_binary(data) ->
        binary_part(data, offset, size)

      fd ->
        case :file.pread(fd, offset, size) do
          {:ok, data} when byte_size(data) == size -> data
          _ -> invalid("cannot read #{file_name(name)}")
        end
    end
  end

  defp decode(data) do
    :erlang.binary_to_term(data, [:safe])
  rescue
    ArgumentError -> invalid("a term that cannot be decoded")
  end

  defp invalid(why),
    do: raise(Invalid, message: "the query index in the cache is damaged: #{why}")

  # The form of the value of each kind of row (see SdmapCore.Query.Index).
  defp valid?({kind, _id}, value) when kind in [:e, :brief, :shown], do: element?(value)

  defp valid?({kind, _id}, value)
       when kind in [:out, :in, :calls, :uses, :reads, :steps, :offered, :intercepted, :followed],
       do: is_list(value) and Enum.all?(value, &link?/1)

  defp valid?({:ref, _kind, _value}, value), do: ids?(value)
  defp valid?({:reaches, _from, _to}, value), do: ids?(value)
  defp valid?({:certain, _from, _to}, value), do: ids?(value)

  defp valid?({:object, _from, _to}, {object, held}) when is_map(held) do
    (object == nil or object?(object)) and
      Enum.all?(held, fn {link, holds} -> match?({_, _}, link) and holds in [:yes, :no] end)
  end

  defp valid?({:object, _from, _to}, value), do: object?(value)

  defp valid?({kind, _id}, value)
       when kind in [:overriders, :contract, :places, :represented, :saving],
       do: ids?(value)

  defp valid?({:going_on, _id}, value),
    do: match?({n, h} when is_integer(n) and is_boolean(h), value)

  defp valid?({:round_calls, _id}, value),
    do:
      is_map(value) and
        Enum.all?(value, fn {key, links} -> is_binary(key) and Enum.all?(links, &link?/1) end)

  defp valid?({:ways, _kind}, {starts, data}), do: is_binary(starts) and is_binary(data)
  defp valid?({:effect, _n}, value), do: link?(value)

  defp valid?({:nodes, _id}, {nodes, round, uses}),
    do: is_list(nodes) and Enum.all?(nodes ++ round, &is_integer/1) and is_map(uses)

  defp valid?({:trigger, _n}, {id, called, sure, possible}),
    do: is_binary(id) and is_boolean(called) and ids?(sure) and ids?(possible)

  defp valid?(kind, value) when kind in [:intercepts, :saving, :unread], do: is_boolean(value)
  defp valid?(:containers, value), do: is_map(value)
  defp valid?(:homes, value), do: ids?(value)

  defp valid?(:times, value),
    do: is_list(value) and Enum.all?(value, &(&1 in [false, true, "started"] or ids?(&1)))

  defp valid?(:gaps, value),
    do:
      is_list(value) and
        Enum.all?(
          value,
          &match?(
            {n, id, up} when is_integer(n) and is_binary(id) and (is_binary(up) or is_nil(up)),
            &1
          )
        )

  defp valid?({:exposed, _id}, value), do: is_integer(value)
  defp valid?({kind, _id}, value) when kind in [:shadow, :stands_for], do: is_binary(value)
  defp valid?(:entries, value), do: is_list(value) and Enum.all?(value, &entry?/1)

  defp valid?(_key, _value), do: false

  defp object?(value), do: value in [:inside, :outside, :mixed, :unclear]

  defp entry?({id, ids, type, technology, exported}),
    do:
      is_binary(id) and ids?(ids) and is_binary(type) and
        (is_nil(technology) or is_binary(technology)) and is_boolean(exported)

  defp entry?(_value), do: false

  defp ids?(value), do: is_list(value) and Enum.all?(value, &is_binary/1)

  defp element?(%Element{} = e),
    do:
      is_binary(e.id) and is_binary(e.type) and is_binary(e.key) and is_binary(e.name) and
        is_binary(e.source) and (is_nil(e.parent) or is_binary(e.parent)) and
        is_list(e.layers) and is_map(e.attributes)

  defp element?(_value), do: false

  defp link?(%Link{} = l),
    do: is_binary(l.type) and is_binary(l.from) and is_binary(l.to) and is_map(l.attributes)

  defp link?(_value), do: false
end
