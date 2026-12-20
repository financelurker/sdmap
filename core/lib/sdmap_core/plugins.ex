# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Plugins do
  @moduledoc """
  The plugins a run may use, by kind and type.

  The core knows no plugin itself; the caller (for example the CLI) passes
  the plugin modules. A module is a connector, analyzer, inferencer,
  dialect or output by the `SdmapSdk` behaviour it declares. Dialects
  (`SdmapSdk.Dialect`) are hooks that the analyzer of their base language
  runs, such as Thymeleaf inside `html`.
  """

  alias SdmapCore.Config
  alias SdmapSdk.Diagnostic

  defstruct connectors: %{}, analyzers: %{}, inferencers: %{}, dialects: %{}, outputs: %{}

  @type t :: %__MODULE__{
          connectors: %{String.t() => module()},
          analyzers: %{String.t() => module()},
          inferencers: %{String.t() => module()},
          dialects: %{String.t() => module()},
          outputs: %{String.t() => module()}
        }

  @kinds [
    {SdmapSdk.Connector, :connectors},
    {SdmapSdk.Analyzer, :analyzers},
    {SdmapSdk.Inferencer, :inferencers},
    {SdmapSdk.Dialect, :dialects},
    {SdmapSdk.Output, :outputs}
  ]

  @doc """
  Registers plugin modules. Raises `ArgumentError` for a module that is no
  plugin, is written for an incompatible SDK version, or repeats a type of
  its kind: these are mistakes of the program that assembles SDMap, not of the
  user.
  """
  @spec new([module()]) :: t()
  def new(modules), do: Enum.reduce(modules, %__MODULE__{}, &register/2)

  defp register(module, acc) do
    Code.ensure_loaded!(module)

    behaviours =
      module.module_info(:attributes) |> Keyword.get_values(:behaviour) |> List.flatten()

    kinds = for {behaviour, kind} <- @kinds, behaviour in behaviours, do: kind
    if kinds == [], do: raise(ArgumentError, "#{inspect(module)} is not an SDMap plugin")

    unless SdmapSdk.compatible?(module.sdk_version()) do
      raise ArgumentError,
            "#{inspect(module)} is written for SDK #{module.sdk_version()}, which is incompatible with #{SdmapSdk.version()}"
    end

    Enum.reduce(kinds, acc, &add(&2, &1, module.type(), module))
  end

  defp add(acc, kind, type, module) do
    if Map.has_key?(Map.fetch!(acc, kind), type),
      do: raise(ArgumentError, "two #{kind} have the type #{inspect(type)}")

    Map.update!(acc, kind, &Map.put(&1, type, module))
  end

  @doc """
  Checks that the configuration names only known plugin types, and that each
  plugin accepts its options. `kinds` selects what to check: a run of
  acquire needs connectors only.
  """
  @spec check(t(), Config.t(), [:connectors | :analyzers | :inferencers | :dialects | :outputs]) ::
          :ok | {:error, [Diagnostic.t()]}
  def check(plugins, config, kinds) do
    entries =
      Enum.flat_map(kinds, fn
        :connectors ->
          for s <- config.sources,
              s.source.mode != :frozen,
              do: {:connectors, s.source.type, s.source.options, s.pointer}

        :analyzers ->
          for a <- config.analyzers, do: {:analyzers, a.type, a.options, a.pointer}

        :inferencers ->
          for i <- config.inferencers, do: {:inferencers, i.type, i.options, i.pointer}

        :dialects ->
          for d <- config.dialects, do: {:dialects, d.type, d.options, d.pointer}

        :outputs ->
          for o <- config.outputs, do: {:outputs, o.type, o.options, o.pointer}
      end)

    errors =
      for {kind, type, options, pointer} <- entries,
          error <- check_entry(plugins, kind, type, options, pointer, config.path),
          do: error

    if errors == [], do: :ok, else: {:error, errors}
  end

  defp check_entry(plugins, kind, type, options, pointer, file) do
    case Map.fetch(Map.fetch!(plugins, kind), type) do
      :error ->
        known = plugins |> Map.fetch!(kind) |> Map.keys() |> Enum.sort() |> Enum.join(", ")

        message =
          "#{pointer}/type: no #{singular(kind)} of type #{inspect(type)} (known: #{known})"

        [
          Diagnostic.error(:unknown_plugin, message, %{
            "file" => file,
            "pointer" => pointer <> "/type"
          })
        ]

      {:ok, module} ->
        option_errors(module.validate_options(options), pointer, file)
    end
  end

  defp option_errors(:ok, _pointer, _file), do: []

  defp option_errors({:error, errors}, pointer, file) do
    for {sub, message} <- errors do
      pointer = pointer <> "/options" <> sub

      Diagnostic.error(:invalid_options, "#{pointer}: #{message}", %{
        "file" => file,
        "pointer" => pointer
      })
    end
  end

  defp singular(:connectors), do: "connector"
  defp singular(:analyzers), do: "analyzer"
  defp singular(:inferencers), do: "inferencer"
  defp singular(:dialects), do: "dialect"
  defp singular(:outputs), do: "output"
end
