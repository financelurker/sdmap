# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSimilarity.Types do
  @moduledoc """
  The kinds of field types that compare across technologies: Java types,
  SQL column types and Protocol Buffers types each map to one of `text`,
  `integer`, `decimal`, `float`, `time`, `boolean`, `binary`, `list`,
  `map` or `reference` (another structure), or `nil` where the type says
  nothing that compares.

  `compatible/2` rates two kinds: 1 for the same kind, 0.5 for kinds that
  hold the same values in another form (such as an integer and a decimal,
  or a time written as text), 0 otherwise, and 0.5 if a kind is unknown.
  """

  @type kind ::
          :text
          | :integer
          | :decimal
          | :float
          | :time
          | :boolean
          | :binary
          | :list
          | :map
          | :reference
          | nil

  @java %{
    "java.lang.String" => :text,
    "char" => :text,
    "java.lang.Character" => :text,
    "java.util.UUID" => :text,
    "byte" => :integer,
    "short" => :integer,
    "int" => :integer,
    "long" => :integer,
    "java.lang.Byte" => :integer,
    "java.lang.Short" => :integer,
    "java.lang.Integer" => :integer,
    "java.lang.Long" => :integer,
    "java.math.BigInteger" => :integer,
    "java.math.BigDecimal" => :decimal,
    "float" => :float,
    "double" => :float,
    "java.lang.Float" => :float,
    "java.lang.Double" => :float,
    "boolean" => :boolean,
    "java.lang.Boolean" => :boolean,
    "java.time.Instant" => :time,
    "java.time.LocalDate" => :time,
    "java.time.LocalDateTime" => :time,
    "java.time.LocalTime" => :time,
    "java.time.OffsetDateTime" => :time,
    "java.time.ZonedDateTime" => :time,
    "java.util.Date" => :time,
    "java.sql.Date" => :time,
    "java.sql.Timestamp" => :time,
    "byte[]" => :binary,
    "java.util.List" => :list,
    "java.util.Set" => :list,
    "java.util.Collection" => :list,
    "java.util.Map" => :map,
    "com.google.protobuf.Timestamp" => :time,
    "com.google.protobuf.ByteString" => :binary
  }

  @proto %{
    "string" => :text,
    "bytes" => :binary,
    "bool" => :boolean,
    "int32" => :integer,
    "int64" => :integer,
    "uint32" => :integer,
    "uint64" => :integer,
    "sint32" => :integer,
    "sint64" => :integer,
    "fixed32" => :integer,
    "fixed64" => :integer,
    "sfixed32" => :integer,
    "sfixed64" => :integer,
    "float" => :float,
    "double" => :float,
    "google.protobuf.Timestamp" => :time,
    "google.protobuf.Duration" => :integer,
    "google.protobuf.StringValue" => :text,
    "google.protobuf.Int64Value" => :integer,
    "google.protobuf.Int32Value" => :integer,
    "google.protobuf.BoolValue" => :boolean,
    "google.protobuf.DoubleValue" => :float
  }

  # SQL types by the first word, upper case, without length or precision.
  @sql %{
    "VARCHAR" => :text,
    "CHAR" => :text,
    "CHARACTER" => :text,
    "NVARCHAR" => :text,
    "NCHAR" => :text,
    "TEXT" => :text,
    "CLOB" => :text,
    "UUID" => :text,
    "VARCHAR2" => :text,
    "SMALLINT" => :integer,
    "INT" => :integer,
    "INTEGER" => :integer,
    "BIGINT" => :integer,
    "TINYINT" => :integer,
    "SERIAL" => :integer,
    "BIGSERIAL" => :integer,
    "SMALLSERIAL" => :integer,
    "DECIMAL" => :decimal,
    "NUMERIC" => :decimal,
    "NUMBER" => :decimal,
    "MONEY" => :decimal,
    "REAL" => :float,
    "FLOAT" => :float,
    "DOUBLE" => :float,
    "BOOLEAN" => :boolean,
    "BOOL" => :boolean,
    "BIT" => :boolean,
    "DATE" => :time,
    "TIME" => :time,
    "TIMESTAMP" => :time,
    "TIMESTAMPTZ" => :time,
    "DATETIME" => :time,
    "BYTEA" => :binary,
    "BLOB" => :binary,
    "VARBINARY" => :binary,
    "JSON" => :map,
    "JSONB" => :map
  }

  @doc """
  The kind of a Java type (a primitive or a class name, as the `jar`
  analyzer writes it), of `known` structures by class name being
  `:reference`.

      iex> SdmapSimilarity.Types.java("java.lang.Long", MapSet.new())
      :integer
      iex> SdmapSimilarity.Types.java("com.example.Address", MapSet.new(["com.example.Address"]))
      :reference
  """
  @spec java(String.t() | nil, MapSet.t()) :: kind()
  def java(nil, _known), do: nil

  def java(type, known) do
    cond do
      Map.has_key?(@java, type) -> @java[type]
      String.ends_with?(type, "[]") -> :list
      MapSet.member?(known, type) -> :reference
      true -> nil
    end
  end

  @doc """
  The kind of a SQL column type.

      iex> SdmapSimilarity.Types.sql("VARCHAR(80)")
      :text
      iex> SdmapSimilarity.Types.sql("timestamp with time zone")
      :time
  """
  @spec sql(String.t() | nil) :: kind()
  def sql(nil), do: nil

  def sql(type) do
    word = type |> String.upcase() |> String.split(["(", " "], parts: 2) |> hd()
    Map.get(@sql, word)
  end

  @doc """
  The kind of a Protocol Buffers field type; a `repeated` field is a list.

      iex> SdmapSimilarity.Types.proto("int64", "optional", MapSet.new())
      :integer
      iex> SdmapSimilarity.Types.proto("string", "repeated", MapSet.new())
      :list
  """
  @spec proto(String.t() | nil, String.t() | nil, MapSet.t()) :: kind()
  def proto(_type, "repeated", _known), do: :list
  def proto(nil, _label, _known), do: nil

  def proto(type, _label, known) do
    cond do
      Map.has_key?(@proto, type) -> @proto[type]
      MapSet.member?(known, type) -> :reference
      true -> nil
    end
  end

  @doc """
  How well two kinds fit, as an integer from 0 to 100.

      iex> SdmapSimilarity.Types.compatible(:integer, :integer)
      100
      iex> SdmapSimilarity.Types.compatible(:integer, :decimal)
      50
      iex> SdmapSimilarity.Types.compatible(:boolean, :time)
      0
  """
  @spec compatible(kind(), kind()) :: 0..100
  def compatible(nil, _), do: 50
  def compatible(_, nil), do: 50
  def compatible(same, same), do: 100

  def compatible(a, b) do
    if MapSet.member?(related(), MapSet.new([a, b])), do: 50, else: 0
  end

  defp related do
    MapSet.new([
      MapSet.new([:integer, :decimal]),
      MapSet.new([:decimal, :float]),
      MapSet.new([:integer, :float]),
      MapSet.new([:time, :text]),
      MapSet.new([:integer, :text]),
      MapSet.new([:decimal, :text]),
      MapSet.new([:reference, :integer]),
      MapSet.new([:reference, :text]),
      MapSet.new([:map, :text]),
      MapSet.new([:binary, :text])
    ])
  end
end
