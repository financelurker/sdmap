# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Dialect.Fragment do
  @moduledoc """
  A node defines a part that other documents, or other places of the same
  document, can include by `name`, such as Thymeleaf's
  `th:fragment="nav"`. The base analyzer records it once, as a shared
  area (`SdmapSdk.Ui.shared_area/5`) whose key is the document's key, ` > `
  and `name`; the elements below the node belong to it.
  """

  @enforce_keys [:node, :name]
  defstruct [:node, :name]

  @type t :: %__MODULE__{node: SdmapSdk.Dialect.node_ref(), name: String.t()}
end
