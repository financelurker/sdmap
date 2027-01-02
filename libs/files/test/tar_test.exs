# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapFiles.TarTest do
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias SdmapFiles.Tar
  alias SdmapTest.CallCount

  doctest SdmapFiles.EntryName

  @moduletag :tmp_dir

  # An entry written by hand, for what :erl_tar does not write.
  defp entry(name, content, opts \\ []) do
    size = Keyword.get(opts, :size, byte_size(content))
    type = Keyword.get(opts, :type, ?0)

    size =
      if opts[:binary_size],
        do: <<0x80, size::88>>,
        else: String.pad_leading(Integer.to_string(size, 8), 11, "0") <> "\0"

    before = pad(name, 100) <> String.duplicate("0000000\0", 3) <> size <> "00000000000\0"
    rest = pad(<<type>> <> pad("", 100) <> "ustar\0" <> "00", 356)
    sum = Enum.sum(:binary.bin_to_list(before <> "        " <> rest))
    checksum = String.pad_leading(Integer.to_string(sum, 8), 6, "0") <> "\0 "
    padding = rem(512 - rem(byte_size(content), 512), 512)
    before <> checksum <> rest <> content <> String.duplicate(<<0>>, padding)
  end

  defp pad(text, size), do: text <> String.duplicate(<<0>>, size - byte_size(text))
  defp archive(entries), do: IO.iodata_to_binary([entries, String.duplicate(<<0>>, 1024)])
  defp all(_name), do: true

  # What :erl_tar of Erlang/OTP writes.
  defp written(files, dir, opts) do
    path = Path.join(dir, "#{System.unique_integer([:positive])}.tar")
    files = for {name, content} <- files, do: {String.to_charlist(name), content}
    :ok = :erl_tar.create(String.to_charlist(path), files, opts)
    File.read!(path)
  end

  property "reads what Erlang/OTP writes, compressed or not", %{tmp_dir: dir} do
    segment = string([?a..?z, ?0..?9, ?-, ?.], min_length: 1, max_length: 60)
    name = map(list_of(segment, min_length: 1, max_length: 6), &("x" <> Enum.join(&1, "/x")))

    check all(
            files <- map_of(name, binary(max_length: 2000), max_length: 12),
            compressed <- boolean(),
            max_runs: 40
          ) do
      archive = written(files, dir, if(compressed, do: [:compressed], else: []))
      assert Tar.read(archive, &all/1) == {:ok, files, []}
    end
  end

  test "keeps only the wanted files, and the last of one name" do
    tar =
      archive([
        entry("./a/", "", type: ?5),
        entry("./a/x", "first"),
        entry("a/y", "other"),
        entry("a/x", "last")
      ])

    assert Tar.read(tar, &(&1 == "a/x")) == {:ok, %{"a/x" => "last"}, []}
    assert Tar.read(:zlib.gzip(tar), &(&1 == "a/x")) == {:ok, %{"a/x" => "last"}, []}
    # Without the blocks that end an archive, and in two members of gzip.
    {first, second} = String.split_at(entry("a", "1") <> entry("b", "2"), 700)
    two = :zlib.gzip(first) <> :zlib.gzip(second)
    assert Tar.read(two, &all/1) == {:ok, %{"a" => "1", "b" => "2"}, []}
  end

  test "reads the long names of GNU tar and the names and sizes of pax" do
    long = String.duplicate("long/", 40) <> "name"
    record = fn text -> "#{byte_size(text) + 4} #{text}\n" end
    pax = record.("path=pax/näme") <> record.("mtime=1767225600") <> record.("size=000003")

    tar =
      archive([
        entry("././@LongLink", long <> <<0>>, type: ?L),
        entry("cut", "gnu"),
        entry("global", record.("path=ignored/it"), type: ?g),
        entry("header", pax, type: ?x),
        entry("cut", "pax", size: 0),
        entry("large", "binary", binary_size: true)
      ])

    assert Tar.read(tar, &all/1) ==
             {:ok, %{long => "gnu", "pax/näme" => "pax", "large" => "binary"}, []}
  end

  test "reports links, devices, large files and unsafe names, and skips them" do
    tar =
      archive([
        entry("link", "", type: ?2, size: 99),
        entry("hard", "", type: ?1),
        entry("device", "", type: ?3),
        entry("large", "12345"),
        entry("../out", "x"),
        entry("/etc/passwd", "x"),
        entry(<<"a", 0xFF>>, "x"),
        entry("good", "1234")
      ])

    assert Tar.read(tar, &all/1, %{max_entry_size: 4}) ==
             {:ok, %{"good" => "1234"},
              [
                {"link", :link},
                {"hard", :link},
                {"device", :unsupported_type},
                {"large", :entry_too_large},
                {4, :unsafe_name},
                {5, :unsafe_name},
                {6, :unsafe_name}
              ]}

    # Nobody wants them: no problem.
    assert Tar.read(archive([entry("link", "", type: ?2)]), fn _ -> false end) == {:ok, %{}, []}
  end

  test "stops at too many entries and at too much content, before it is all inflated" do
    tar = archive(for i <- 1..5, do: entry("f#{i}", "x"))
    assert Tar.read(tar, &all/1, %{max_entries: 4}) == {:error, :too_many_entries}
    assert Tar.read(tar, &all/1, %{max_total_size: 100}) == {:error, :archive_too_large}

    bomb = :zlib.gzip(archive([entry("bomb", String.duplicate(<<0>>, 50_000_000))]))
    assert byte_size(bomb) < 60_000

    for wanted? <- [&all/1, fn _ -> false end] do
      assert Tar.read(bomb, wanted?, %{max_total_size: 1_000_000}) ==
               {:error, :archive_too_large}
    end
  end

  test "is an error for a broken archive" do
    tar = entry("a", String.duplicate("x", 3000)) <> String.duplicate(<<0>>, 1024)
    gz = :zlib.gzip(tar)

    assert Tar.read(binary_part(tar, 0, 1000), &all/1) == {:error, :truncated}
    assert Tar.read(binary_part(tar, 0, 1000), fn _ -> false end) == {:error, :truncated}
    assert Tar.read(binary_part(tar, 0, 100), &all/1) == {:error, :truncated}
    assert Tar.read(binary_part(gz, 0, 40), &all/1) == {:error, :truncated}
    assert Tar.read("b" <> binary_part(tar, 1, 2000), &all/1) == {:error, :corrupt_header}
    assert Tar.read(String.duplicate("text ", 200), &all/1) == {:error, :corrupt_header}
    assert Tar.read(<<0x1F, 0x8B, 8, 0, "garbage garbage">>, &all/1) == {:error, :corrupt_data}

    for header <- ["5 path=a\n", "99 path=a\n", "x", "9 size=x\n", "-3 a\n", "4 a\n"] do
      tar = archive([entry("h", header, type: ?x), entry("a", "")])
      assert Tar.read(tar, &all/1) == {:error, :corrupt_header}
    end

    # A header that describes a file that does not follow.
    assert Tar.read(archive([entry("h", "a\0", type: ?L)]), &all/1) == {:error, :truncated}
  end

  property "never raises" do
    good = archive([entry("a", "content"), entry("h", "10 path=b\n", type: ?x), entry("c", "x")])

    check all(at <- integer(0..(byte_size(good) - 1)), byte <- integer(0..255), max_runs: 300) do
      {before, <<_, rest::binary>>} = :erlang.split_binary(good, at)
      result = Tar.read(before <> <<byte>> <> rest, &all/1)
      assert match?({:ok, _, _}, result) or match?({:error, _}, result)
    end
  end

  test "grows with the archive" do
    count = fn n ->
      tar = :zlib.gzip(archive(for i <- 1..n, do: entry("f#{i}", String.duplicate("x", 900))))
      CallCount.total([Tar, :zlib], fn -> Tar.read(tar, &all/1) end)
    end

    {n, twice} = {count.(200), count.(400)}
    assert twice < 2.2 * n
  end
end
