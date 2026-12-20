# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.Report do
  @moduledoc """
  Shared argument handling and output for the `sdmap.check.*` Mix tasks.
  """

  @doc "Returns the repository root from the task arguments, `..` by default."
  @spec root([String.t()]) :: Path.t()
  def root([]), do: ".."
  def root([root]), do: root
  def root(_args), do: Mix.raise("expected at most one argument: the repository root")

  @doc """
  Prints the findings of a check and raises if there are any. `checked` is
  the number of items the check looked at.
  """
  @spec finish([String.t()], String.t(), non_neg_integer()) :: :ok
  def finish([], label, checked) do
    Mix.shell().info("#{label}: #{checked} checked, no issues")
  end

  def finish(lines, label, _checked) do
    shell = Mix.shell()
    Enum.each(lines, &shell.error/1)
    Mix.raise("#{label}: #{length(lines)} issue(s)")
  end
end
