# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapFiles.Tar do
  @moduledoc """
  Reads the wanted files of a TAR archive from memory, compressed with gzip
  or not, defensively.

  Archives are untrusted input. This reader never writes entries to disk. It
  inflates an archive piece by piece and keeps only the files that the
  caller wants, within limits:

    * `max_entries`: entries in the archive
    * `max_entry_size`: bytes of one file
    * `max_total_size`: bytes of the whole archive after decompression, of
      the files that nobody wants, too

  It reads the formats `ustar` and `pax` and the long names of GNU tar. A
  wanted file is skipped with a reported problem when it is a link or
  another entry without content of its own, or too large. So is every entry
  whose name is unsafe (`SdmapFiles.EntryName`). Of several entries with one
  name the last one counts, as when the archive is unpacked. An archive that
  is broken or exceeds another limit is an error.
  """

  alias SdmapFiles.EntryName

  @block 512
  @mib 1_048_576
  # The names and sizes that an entry before the file itself gives.
  @max_header_size @mib

  @default_limits %{
    max_entries: 100_000,
    max_entry_size: 64 * @mib,
    max_total_size: 2048 * @mib
  }

  @typedoc "Limits, see the module documentation."
  @type limits :: %{
          optional(:max_entries) => pos_integer(),
          optional(:max_entry_size) => pos_integer(),
          optional(:max_total_size) => pos_integer()
        }

  @typedoc "Why an entry was skipped, with its name (or index, if the name is unusable)."
  @type problem :: {String.t() | non_neg_integer(), atom()}

  @doc """
  The files of an archive that `wanted?` accepts the name of, with their
  content, and the problems of skipped entries. A leading `./` is no part of
  a name. `limits` are those that differ from the default ones.
  """
  @spec read(binary(), (String.t() -> boolean()), limits()) ::
          {:ok, %{String.t() => binary()}, [problem()]} | {:error, atom()}
  def read(archive, wanted?, limits \\ %{}),
    do: stream(archive, wanted?, Map.merge(@default_limits, limits))

  defp stream(<<0x1F, 0x8B, _::binary>> = archive, wanted?, limits) do
    z = :zlib.open()

    try do
      # The header of gzip (16 more than the largest window), and the next
      # member, if there are several.
      :ok = :zlib.inflateInit(z, 31, :reset)
      files(%{z: z, input: archive, rest: "", left: limits.max_total_size}, wanted?, limits)
    rescue
      ErlangError -> {:error, :corrupt_data}
    after
      :zlib.close(z)
    end
  end

  defp stream(archive, wanted?, limits) do
    if byte_size(archive) > limits.max_total_size,
      do: {:error, :archive_too_large},
      else: files(%{z: nil, input: nil, rest: archive, left: 0}, wanted?, limits)
  end

  defp files(source, wanted?, limits) do
    ctx = %{wanted?: wanted?, limits: limits}
    entries(source, %{}, {%{}, [], 0}, ctx)
  end

  # `extra` is what the entries before a file say of it: its name and size.
  defp entries(source, extra, {files, problems, index} = acc, ctx) do
    with {:ok, block, source} <- take(source, @block),
         {:ok, header} <- header(block),
         :ok <- check(index < ctx.limits.max_entries, :too_many_entries) do
      entry(header, source, extra, acc, ctx)
    else
      # Two blocks of zeros end an archive; some tools leave them out.
      :end when extra == %{} -> {:ok, files, Enum.reverse(problems)}
      :end -> {:error, :truncated}
      {:error, _} = error -> error
    end
  end

  # What a pax header or GNU tar says of the next entry.
  defp entry(%{type: type, size: size}, source, extra, {files, problems, index}, ctx)
       when type in [?x, ?g, ?L, ?K] do
    with :ok <- check(size <= @max_header_size, :corrupt_header),
         {:ok, content, source} <- content(source, size),
         {:ok, more} <- extra(type, content) do
      entries(source, Map.merge(extra, more), {files, problems, index + 1}, ctx)
    end
  end

  defp entry(header, source, extra, {files, problems, index}, ctx) do
    %{name: name, size: size, type: type} = Map.merge(header, extra)
    name = String.replace_prefix(name, "./", "")

    case plan(name, size, type, ctx) do
      :keep ->
        with {:ok, content, source} <- content(source, size),
             do: entries(source, %{}, {Map.put(files, name, content), problems, index + 1}, ctx)

      skip ->
        problems =
          case skip do
            :skip -> problems
            :unsafe_name -> [{index, :unsafe_name} | problems]
            reason -> [{name, reason} | problems]
          end

        # A link has no content, whatever its size says.
        size = if type in [?1, ?2], do: 0, else: size

        with {:ok, source} <- skip(source, padded(size)),
             do: entries(source, %{}, {files, problems, index + 1}, ctx)
    end
  end

  defp plan(name, size, type, ctx) do
    cond do
      type == ?5 -> :skip
      not EntryName.safe?(name) -> :unsafe_name
      not ctx.wanted?.(name) -> :skip
      type in [?1, ?2] -> :link
      type not in [?0, 0, ?7] -> :unsupported_type
      size > ctx.limits.max_entry_size -> :entry_too_large
      true -> :keep
    end
  end

  defp header(<<0::size(@block)-unit(8)>>), do: :end

  defp header(
         <<name::binary-size(100), _mode::binary-size(24), size::binary-size(12),
           _mtime::binary-size(12), checksum::binary-size(8), type, _link::binary-size(100),
           magic::binary-size(6), _owner::binary-size(82), prefix::binary-size(155), _::binary>> =
           block
       ) do
    with {:ok, size} <- number(size),
         {:ok, checksum} <- number(checksum),
         :ok <- check(checksum == checksum(block), :corrupt_header) do
      # Other formats keep something else where ustar has the prefix.
      prefix = if magic == "ustar\0", do: text(prefix), else: ""
      name = if prefix == "", do: text(name), else: prefix <> "/" <> text(name)
      {:ok, %{name: name, size: size, type: type}}
    end
  end

  # The sum of all bytes, those of the checksum itself counted as spaces.
  defp checksum(<<before::binary-size(148), _::binary-size(8), rest::binary>>),
    do: sum(before, 0) + 8 * ?\s + sum(rest, 0)

  defp sum(<<byte, rest::binary>>, n), do: sum(rest, n + byte)
  defp sum(<<>>, n), do: n

  # Octal digits, or a binary number after the byte 0x80.
  defp number(<<0x80, value::binary>>), do: {:ok, :binary.decode_unsigned(value)}

  defp number(field) do
    case field |> text() |> String.trim(" ") |> Integer.parse(8) do
      {value, ""} when value >= 0 -> {:ok, value}
      _ -> {:error, :corrupt_header}
    end
  end

  # A field up to its first NUL byte.
  defp text(field), do: field |> :binary.split(<<0>>) |> hd()

  defp extra(?L, content), do: {:ok, %{name: text(content)}}
  defp extra(?x, content), do: pax(content, %{})
  defp extra(_type, _content), do: {:ok, %{}}

  # Records such as "20 path=lib/shop.app\n", each with its own length first.
  defp pax("", extra), do: {:ok, extra}

  defp pax(content, extra) do
    with {length, " " <> rest} <- Integer.parse(content),
         size = length - (byte_size(content) - byte_size(rest)) - 1,
         true <- size >= 0 and size < byte_size(rest),
         {record, "\n" <> rest} <- :erlang.split_binary(rest, size),
         [key, value] <- :binary.split(record, "="),
         {:ok, more} <- pax_value(key, value) do
      pax(rest, Map.merge(extra, more))
    else
      _ -> {:error, :corrupt_header}
    end
  end

  defp pax_value("path", path), do: {:ok, %{name: path}}

  defp pax_value("size", size) do
    case Integer.parse(size) do
      {size, ""} when size >= 0 -> {:ok, %{size: size}}
      _ -> :error
    end
  end

  defp pax_value(_key, _value), do: {:ok, %{}}

  ## The archive as a stream of bytes

  defp content(source, size) do
    case take(source, padded(size)) do
      # A copy, so that the piece of the archive it was part of is freed.
      {:ok, padded, source} -> {:ok, :binary.copy(binary_part(padded, 0, size)), source}
      :end -> {:error, :truncated}
      error -> error
    end
  end

  defp padded(size), do: div(size + @block - 1, @block) * @block

  # The next `size` bytes; `:end` if there are none at all.
  defp take(source, size), do: take(source, size, [], 0)

  defp take(%{rest: rest} = source, size, acc, got) when got + byte_size(rest) >= size do
    {last, rest} = :erlang.split_binary(rest, size - got)
    {:ok, IO.iodata_to_binary(Enum.reverse([last | acc])), %{source | rest: rest}}
  end

  defp take(%{rest: rest} = source, size, acc, got) do
    case more(source) do
      {:ok, source} -> take(source, size, [rest | acc], got + byte_size(rest))
      :end -> if got + byte_size(rest) == 0, do: :end, else: {:error, :truncated}
      error -> error
    end
  end

  defp skip(%{rest: rest} = source, size) when byte_size(rest) >= size,
    do: {:ok, %{source | rest: rest |> :erlang.split_binary(size) |> elem(1)}}

  defp skip(%{rest: rest} = source, size) do
    case more(source) do
      {:ok, source} -> skip(source, size - byte_size(rest))
      :end -> {:error, :truncated}
      error -> error
    end
  end

  # Replaces the bytes at hand with the next ones that gzip inflates.
  defp more(%{z: nil}), do: :end

  defp more(source) do
    {status, out} = :zlib.safeInflate(source.z, source.input)
    left = source.left - IO.iodata_length(out)

    cond do
      left < 0 ->
        {:error, :archive_too_large}

      status == :finished ->
        {:ok, %{source | z: nil, rest: IO.iodata_to_binary(out), left: left}}

      true ->
        {:ok, %{source | input: "", rest: IO.iodata_to_binary(out), left: left}}
    end
  end

  defp check(true, _reason), do: :ok
  defp check(false, reason), do: {:error, reason}
end
