# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSpec.Id do
  @moduledoc """
  Content-derived identifiers.

  An identifier is the SHA-256 digest of a canonical form, written as 64
  lowercase hexadecimal digits. It never depends on counters, process
  identifiers, references or timestamps, so the same content always gets the
  same identifier.
  """

  alias SdmSpec.CanonicalJson

  @typedoc "64 lowercase hexadecimal digits."
  @type t :: String.t()

  @doc """
  The identifier of an element: the digest of the canonical JSON array
  `[type, source, key]`.

      iex> SdmSpec.Id.element_id("class", "app", "com.example.Foo") |> byte_size()
      64
  """
  @spec element_id(String.t(), String.t(), String.t()) :: t()
  def element_id(type, source, key)
      when is_binary(type) and is_binary(source) and is_binary(key) do
    digest(CanonicalJson.encode!([type, source, key]))
  end

  @doc """
  The identifier of a value: the digest of its canonical JSON encoding. The
  snapshot identifier of a source is the value identifier of its entry in the
  snapshot manifest.
  """
  @spec value_id(term()) :: t()
  def value_id(value), do: digest(CanonicalJson.encode!(value))

  @doc "The SHA-256 digest of raw bytes, as 64 lowercase hexadecimal digits."
  @spec digest(iodata()) :: t()
  def digest(data), do: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)
end
