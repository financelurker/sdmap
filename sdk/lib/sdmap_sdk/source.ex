# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Source do
  @moduledoc """
  A source as configured, handed to its connector during acquire.

  `base_dir` is the absolute project folder: the directory of the
  configuration file, or the folder of a project that SDMap keeps the
  configuration of elsewhere. Connectors resolve relative paths in their
  options against it.
  """

  @enforce_keys [:id, :type, :mode, :base_dir]
  defstruct [:id, :type, :mode, :base_dir, revision: nil, options: %{}]

  @type t :: %__MODULE__{
          id: String.t(),
          type: String.t(),
          mode: :frozen | :pinned | :refreshed,
          base_dir: Path.t(),
          revision: String.t() | nil,
          options: map()
        }
end
