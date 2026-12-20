# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapJavaArchive.TestHelper do
  @moduledoc false

  # The sample app of the JAR plugin's tests: real class files built by javac.
  @fixture Path.expand("../../../plugins/jar/test/fixtures/sample-app/sample-app.jar", __DIR__)

  def fixture, do: File.read!(@fixture)

  @doc "Builds a ZIP in memory from `{name, content}` pairs with :zip."
  def zip(files) do
    {:ok, {_, bytes}} =
      :zip.create(
        ~c"t.zip",
        for({name, content} <- files, do: {String.to_charlist(name), content}),
        [:memory]
      )

    bytes
  end

  @doc """
  Writes a ZIP of stored entries by hand, for layouts that :zip does not
  write. Options:

    * `prefix`: bytes before the archive, such as a launch script
    * `absolute`: whether offsets count from the start of the file (as
      Spring Boot 2.2 and later write them) instead of the archive
    * `zip64`: whether to write ZIP64 records, with every 32-bit size and
      offset saturated
  """
  def stored_zip(files, opts \\ []) do
    prefix = Keyword.get(opts, :prefix, "")
    zip64 = Keyword.get(opts, :zip64, false)
    base = if Keyword.get(opts, :absolute, false), do: byte_size(prefix), else: 0
    max = 0xFFFFFFFF

    {locals, centrals, _} =
      Enum.reduce(files, {[], [], 0}, fn {name, content}, {locals, centrals, pos} ->
        crc = :erlang.crc32(content)
        size = byte_size(content)
        {size32, offset32} = if zip64, do: {max, max}, else: {size, base + pos}

        local_extra =
          if zip64,
            do: <<1::16-little, 16::16-little, size::64-little, size::64-little>>,
            else: ""

        local =
          <<0x04034B50::32-little, 45::16-little, 0::16, 0::16, 0::32, crc::32-little,
            size32::32-little, size32::32-little, byte_size(name)::16-little,
            byte_size(local_extra)::16-little>> <> name <> local_extra <> content

        extra =
          if zip64,
            do:
              <<1::16-little, 24::16-little, size::64-little, size::64-little,
                base + pos::64-little>>,
            else: ""

        central =
          <<0x02014B50::32-little, 45::16-little, 45::16-little, 0::16, 0::16, 0::32,
            crc::32-little, size32::32-little, size32::32-little, byte_size(name)::16-little,
            byte_size(extra)::16-little, 0::16, 0::16, 0::16, 0::32, offset32::32-little>> <>
            name <> extra

        {[local | locals], [central | centrals], pos + byte_size(local)}
      end)

    body = IO.iodata_to_binary(Enum.reverse(locals))
    cd = IO.iodata_to_binary(Enum.reverse(centrals))
    n = length(files)
    cd_offset = base + byte_size(body)
    record_offset = cd_offset + byte_size(cd)

    tail =
      if zip64 do
        <<0x06064B50::32-little, 44::64-little, 45::16-little, 45::16-little, 0::32, 0::32,
          n::64-little, n::64-little, byte_size(cd)::64-little, cd_offset::64-little,
          0x07064B50::32-little, 0::32, record_offset::64-little, 1::32-little,
          0x06054B50::32-little, 0::16, 0::16, 0xFFFF::16-little, 0xFFFF::16-little,
          max::32-little, max::32-little, 0::16>>
      else
        <<0x06054B50::32-little, 0::16, 0::16, n::16-little, n::16-little,
          byte_size(cd)::32-little, cd_offset::32-little, 0::16>>
      end

    prefix <> body <> cd <> tail
  end
end
