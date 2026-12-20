# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Item do
  @moduledoc """
  One item a connector delivers for the snapshot.

  * `key`: unique within the source, for example `"artifact"`
  * `content`: the bytes, either in memory or as a file SDMap copies from
  * `origin`: where the item was read from, for example a path or URL
  * `revision`: which version of the item this is, for example
    `"sha256:<digest>"` or a commit id

  SDMap computes digest and size, and records the retrieval time.
  """

  @enforce_keys [:key, :content, :origin, :revision]
  defstruct [:key, :content, :origin, :revision]

  @type t :: %__MODULE__{
          key: String.t(),
          content: {:binary, binary()} | {:file, Path.t()},
          origin: String.t(),
          revision: String.t()
        }
end
