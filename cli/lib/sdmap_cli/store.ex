# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Store do
  @moduledoc """
  Answers `sdmap query` and `sdmap diagram` from the query index in the cache
  (see `SdmapCore.QueryStore`) when there is one, which takes milliseconds;
  otherwise, or if the index turns out to be damaged, from the map cache
  as before, which takes as long as loading the map.
  """

  alias SdmapCore.{Config, Plugins, QueryStore}

  @doc """
  Runs `with_store` with the open store of the configuration at
  `config_path`, or `without` if there is none or it cannot be used. A
  store that cannot be used adds its warning to standard error. Both give
  an exit code, what to print or keep, and standard error.
  """
  @spec answer(Path.t(), [module()], (QueryStore.t() -> answer), (-> answer)) :: answer
        when answer: {non_neg_integer(), term(), iodata()}
  def answer(config_path, plugins, with_store, without) do
    make_room()

    with {:ok, config} <- Config.load(config_path),
         {:ok, store} <- QueryStore.open(config, Plugins.new(plugins)) do
      case QueryStore.with_store(store, with_store) do
        {:error, warning} -> warned(warning, without)
        result -> result
      end
    else
      {:error, %SdmapSdk.Diagnostic{} = warning} -> warned(warning, without)
      _no_store -> without.()
    end
  end

  @doc """
  Gives the process that answers a question 16 MB of memory at once: to grow
  up to that step by step takes longer than most answers.
  """
  @spec make_room() :: :ok
  def make_room do
    Process.flag(:min_heap_size, 2_000_000)
    :ok
  end

  defp warned(warning, without) do
    {code, out, err} = without.()
    {code, out, [SdmapCli.format(warning), "\n", err]}
  end
end
