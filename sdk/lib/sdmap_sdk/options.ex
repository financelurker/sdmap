# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Options do
  @moduledoc """
  Checks of the `options` that the configuration gives a plugin, for the
  callback `validate_options/1` of every kind of plugin.
  """

  @typedoc "What a check of options answers."
  @type result :: :ok | {:error, [SdmapSpec.error()]}

  @doc """
  Checks each option with `errors_of`, which gives the errors of a key and
  its value, in the order of the keys.

      iex> SdmapSdk.Options.check(%{}, fn _key, _value -> [] end)
      :ok
      iex> SdmapSdk.Options.check(%{"b" => "x", "a" => "y"}, &[{"/" <> &1, &2 <> " is wrong"}])
      {:error, [{"/a", "y is wrong"}, {"/b", "x is wrong"}]}
  """
  @spec check(map(), (String.t(), term() -> [SdmapSpec.error()])) :: result()
  def check(options, errors_of) do
    options |> Enum.sort() |> Enum.flat_map(fn {k, v} -> errors_of.(k, v) end) |> result()
  end

  @doc """
  Checks the options of a plugin, named `plugin` in the errors, whose only
  option is a `path` relative to the configuration.

      iex> SdmapSdk.Options.check_path(%{"path" => "target/app.jar"}, "jar connector")
      :ok
      iex> SdmapSdk.Options.check_path(%{"path" => "../app.jar", "a" => 1}, "jar connector")
      {:error,
       [
         {"/path", "must be a relative path without .. segments"},
         {"/a", "is not an option of the jar connector"}
       ]}
      iex> SdmapSdk.Options.check_path(%{}, "jar connector")
      {:error, [{"", "is missing the member path"}]}
      iex> SdmapSdk.Options.check_path(%{"path" => ""}, "jar connector")
      {:error, [{"/path", "must be a non-empty string"}]}
  """
  @spec check_path(map(), String.t()) :: result()
  def check_path(options, plugin) do
    {path, others} = Map.split(options, ["path"])

    unknown =
      for key <- others |> Map.keys() |> Enum.sort(),
          do: {"/" <> key, "is not an option of the #{plugin}"}

    result(path_errors(path) ++ unknown)
  end

  defp path_errors(%{"path" => path}) when is_binary(path) and path != "" do
    if Path.type(path) == :relative and ".." not in Path.split(path),
      do: [],
      else: [{"/path", "must be a relative path without .. segments"}]
  end

  defp path_errors(%{"path" => _}), do: [{"/path", "must be a non-empty string"}]
  defp path_errors(_), do: [{"", "is missing the member path"}]

  defp result([]), do: :ok
  defp result(errors), do: {:error, errors}
end
