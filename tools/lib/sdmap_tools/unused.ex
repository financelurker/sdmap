# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.Unused do
  @moduledoc """
  Finds public functions that nothing in the product uses.

  Erlang's `xref` reads the calls from the compiled modules. A function is
  used if a call leads to it, directly or through others, from where the
  product starts or from what others call by a convention:

    * the module `SdmapCli`, which the release starts, and Mix tasks;
    * callbacks of a behaviour, macros, and what the compiler makes.

  So functions that only call each other are unused, and so are those that
  only tests call. A function with default arguments counts as one: it is
  reported with all of its arguments, if none of its forms is used.

  `xref` does not see a call while another module is compiled, from a
  `mix.exs`, or of a function whose name is only known when it runs.
  `priv/unused.txt` lists these, and the functions that tests need to check
  code of the product.
  """

  @known_file Path.expand("../../priv/unused.txt", __DIR__)
  @external_resource @known_file
  @known @known_file
         |> File.read!()
         |> String.split("\n", trim: true)
         |> Enum.reject(&String.starts_with?(&1, "#"))

  @generated ~w(__info__ module_info __struct__ child_spec __impl__ impl_for impl_for!
                __protocol__ behaviour_info $handle_undefined_function)a

  @doc "The functions that may stay, as `Module.function/arity`."
  @spec known() :: [String.t()]
  def known, do: @known

  @doc """
  The unused functions of the modules in the folders `dirs`, sorted, and how
  many functions there are. `others` are the folders of what they depend on.
  """
  @spec find([Path.t()], [Path.t()]) :: {[String.t()], non_neg_integer()}
  def find(dirs, others \\ []) do
    Enum.each(dirs ++ others, &Code.append_path/1)
    {calls, functions, exported} = calls(dirs)

    modules = functions |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    callbacks = Map.new(modules, &{&1, callbacks(&1)})
    starts = Enum.filter(functions, &start?(&1, callbacks))
    used = reach(starts, calls, MapSet.new(starts))
    shorter = for m <- modules, pair <- shorter(m), into: %{}, do: pair

    unused =
      for f <- exported, not MapSet.member?(used, f), not is_map_key(shorter, f), do: f

    # A function is used if one of its shorter forms is, which calls it.
    {unused |> Enum.map(&name/1) |> Enum.sort(), length(exported)}
  end

  defp calls(dirs) do
    {:ok, xref} = :xref.start([])
    :xref.set_default(xref, warnings: false, verbose: false)
    for dir <- dirs, do: {:ok, _} = :xref.add_directory(xref, String.to_charlist(dir))
    {:ok, calls} = :xref.q(xref, ~c"E")
    {:ok, functions} = :xref.q(xref, ~c"X + L")
    {:ok, exported} = :xref.q(xref, ~c"X")
    :xref.stop(xref)

    {Enum.group_by(calls, &elem(&1, 0), &elem(&1, 1)), functions, exported}
  end

  defp start?({module, name, arity}, callbacks) do
    module == SdmapCli or name in @generated or {name, arity} in callbacks[module] or
      String.starts_with?(Atom.to_string(name), "MACRO-") or
      String.starts_with?(Atom.to_string(module), "Elixir.Mix.Tasks.")
  end

  defp callbacks(module) do
    for {:behaviour, behaviours} <- module.module_info(:attributes),
        behaviour <- behaviours,
        Code.ensure_loaded?(behaviour),
        callback <- behaviour.behaviour_info(:callbacks),
        into: MapSet.new(),
        do: callback
  end

  defp reach([], _calls, seen), do: seen

  defp reach([function | rest], calls, seen) do
    new = calls |> Map.get(function, []) |> Enum.reject(&MapSet.member?(seen, &1)) |> Enum.uniq()
    reach(new ++ rest, calls, Enum.into(new, seen))
  end

  # The forms of a module's functions that leave out default arguments.
  defp shorter(module) do
    for {:docs_v1, _, _, _, _, _, docs} <- [Code.fetch_docs(module)],
        {{:function, name, arity}, _, _, _, %{defaults: defaults}} <- docs,
        n <- (arity - defaults)..(arity - 1)//1,
        do: {{module, name, n}, arity}
  end

  defp name({module, name, arity}), do: "#{inspect(module)}.#{name}/#{arity}"
end
