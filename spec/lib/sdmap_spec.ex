# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec do
  @moduledoc """
  Open specification of the Software Documentation Map (SDMap), version 0.1.0.

  This package ships the machine-readable schemas of the map, the snapshot
  manifest and the project configuration, together with reference code:

    * `SdmapSpec.CanonicalJson`: the canonical JSON encoding all documents use
    * `SdmapSpec.Id`: content-derived identifiers
    * `SdmapSpec.Schema`: a validator for the JSON Schema subset the schemas use
    * `SdmapSpec.Rules`: the rules a schema cannot express, such as references
      between parts of a document

  The specification text lives in `docs/` next to this package.
  """

  alias SdmapSpec.{Rules, Schema}

  @version "0.1.0"
  @kinds [:map, :snapshot, :config, :user_config]

  @typedoc "The kinds of documents the specification defines."
  @type kind :: :map | :snapshot | :config | :user_config

  @typedoc """
  A validation error: a JSON Pointer (RFC 6901) to the offending value, and a
  message in English.
  """
  @type error :: {pointer :: String.t(), message :: String.t()}

  for kind <- @kinds do
    path = Path.join([__DIR__, "..", "priv", "schemas", "#{kind}.schema.json"])
    @external_resource path
    defp schema_source(unquote(kind)), do: unquote(File.read!(path))
  end

  @doc "The version of the specification this package implements."
  @spec version() :: String.t()
  def version, do: @version

  @doc "The document kinds the specification defines."
  @spec kinds() :: [kind()]
  def kinds, do: @kinds

  @doc """
  The JSON Schema of a document kind, decoded. The schemas are embedded at
  compile time, so they are available in every packaging, including escripts.
  """
  @spec schema(kind()) :: map()
  def schema(kind) when kind in @kinds, do: JSON.decode!(schema_source(kind))

  @internal_attributes [__DIR__, "..", "priv", "schemas", "map.schema.json"]
                       |> Path.join()
                       |> File.read!()
                       |> JSON.decode!()
                       |> get_in(["$defs", "internal_attributes", "enum"])

  @doc """
  The attributes of elements that hold data for tools to work with, not
  facts for a reader. A viewer shows any other attribute.

      iex> "control_flow" in SdmapSpec.internal_attributes()
      true
      iex> "stereotypes" in SdmapSpec.internal_attributes()
      false
  """
  @spec internal_attributes() :: [String.t()]
  def internal_attributes, do: @internal_attributes

  @doc """
  Validates a decoded JSON document of the given kind against its schema and
  the rules in `SdmapSpec.Rules`. Returns all errors, sorted by pointer.

  Rules run only when the document matches the schema, because they rely on
  its structure.
  """
  @spec validate(kind(), term()) :: :ok | {:error, [error()]}
  def validate(kind, document) when kind in @kinds do
    with :ok <- Schema.validate(schema(kind), document) do
      Rules.check(kind, document)
    end
  end
end
