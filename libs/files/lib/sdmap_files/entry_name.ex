# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapFiles.EntryName do
  @moduledoc "Names of the entries of archives, which are untrusted input."

  @doc """
  Whether the name is a path within the archive: in UTF-8, neither absolute
  nor with a `..` segment, a backslash or a NUL byte.

      iex> SdmapFiles.EntryName.safe?("lib/shop/ebin/shop.app")
      true
      iex> SdmapFiles.EntryName.safe?("lib/../../etc/passwd")
      false
  """
  @spec safe?(binary()) :: boolean()
  def safe?(name) do
    name != "" and String.valid?(name) and not String.starts_with?(name, "/") and
      not String.contains?(name, ["\\", <<0>>]) and ".." not in String.split(name, "/")
  end
end
