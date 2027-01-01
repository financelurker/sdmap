# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Unreadable do
  @moduledoc """
  Runs a step over all code so that code which the step cannot take ends
  neither the analysis nor the map: only the control flow of the method with
  that code is cut. The method, its annotations and its calls stay, and what
  reads a control flow already takes a cut one as not known. A step gets
  classes (`run/2`), or is an analyzer that gets the map so far (`analyze/2`).

  Only what the content of the code causes is taken so: an exception. Other
  ends depend on the machine, and a map must not: no memory (the limit of the
  system, or a process that is killed), a timeout, and a process that ends
  otherwise. They end the step as before.

  A step that fails is run again with the code of half of the methods cut, and so on
  into each half that fails alone. Where one method is the cause, the code looked at again is
  about twice that of the step, in two runs for each halving. A step that
  fails only with several methods together, or with so many that 200 runs do not find them,
  fails as before.
  """

  alias SdmapSdk.{Analyzer, Diagnostic, Element}
  alias SdmapSdk.Analyzer.{Contribution, Input}

  # About 34 find one method among 100,000.
  @runs 200
  @cut %{
    "nodes" => [%{"kind" => "initial"}],
    "edges" => [],
    "regions" => [],
    "truncated" => true
  }

  @typedoc "The key of a method, or of a class with all its code, and where a step failed on it."
  @type failure :: %{code: String.t(), place: String.t()}

  @typedoc "A class as `SdmapJavaArchive.ClassFile` gives it, or an element of the map."
  @type item ::
          %{:name => String.t(), :methods => [map()], optional(atom()) => term()} | Element.t()

  @doc """
  What `step` gives for the items, and the methods that were cut for it, in the
  order of the items.
  """
  @spec run([item()], ([item()] -> result)) :: {result, [failure()]} when result: term()
  def run(items, step) do
    case attempt(items, step) do
      {:ok, result} -> {result, []}
      {:failed, error, stacktrace} -> again(items, step, error, stacktrace)
    end
  end

  @doc """
  What `analyze` gives for the input of an analyzer, with an error for each method
  whose code it could not take.
  """
  @spec analyze(Input.t(), (Input.t() -> result)) :: result
        when result: {:ok, Contribution.t()} | {:error, [Diagnostic.t()]}
  def analyze(input, analyze) do
    case attempt(input, analyze) do
      {:ok, result} -> result
      {:failed, error, stacktrace} -> analyze_again(input, analyze, error, stacktrace)
    end
  end

  # What it finds without some of the code is not what another build may keep.
  defp analyze_again(%{elements: elements} = input, analyze, error, stacktrace) do
    input = %{input | keep: &Analyzer.keep_nothing/2}
    {result, failures} = again(elements, &analyze.(%{input | elements: &1}), error, stacktrace)
    sources = Map.new(elements, &{&1.key, &1.source})

    with {:ok, c} <- result do
      errors = for f <- failures, do: error(f, %{"source" => sources[f.code]})
      {:ok, %{c | diagnostics: errors ++ c.diagnostics}}
    end
  end

  defp again(items, step, error, stacktrace) do
    methods = for item <- items, key <- with_code(item), do: key
    alone = &(items |> cut(fn m -> m not in &1 end) |> attempt(step))
    found = failing(halves(methods), &alone.(MapSet.new(&1)), %{}, @runs)
    if found == %{}, do: reraise(error, stacktrace)

    failures = for key <- methods, place = found[key], do: %{code: key, place: place}
    {items |> without(failures) |> step.(), failures}
  end

  @doc "The control flow of a method whose code is not known."
  @spec cut() :: map()
  def cut, do: @cut

  @doc "The items with the control flows of these methods cut."
  @spec without([item], [failure()]) :: [item] when item: item()
  def without(items, []), do: items

  def without(items, failures) do
    failed = MapSet.new(failures, & &1.code)
    cut(items, &(&1 in failed))
  end

  @doc "The error that says so: it is one of SDMap, not of the code."
  @spec error(failure(), map()) :: Diagnostic.t()
  def error(%{code: key, place: place}, location) do
    Diagnostic.error(
      :unreadable_code,
      "the code of #{key} is not in the map: SDMap failed on it (#{place})",
      Map.put(location, "method", key)
    )
  end

  @doc "What `fun` gives, or the exception that the content caused."
  @spec attempt(input, (input -> result)) :: {:ok, result} | {:failed, Exception.t(), list()}
        when input: term(), result: term()
  def attempt(input, fun) do
    {:ok, fun.(input)}
  rescue
    error in SystemLimitError -> reraise(error, __STACKTRACE__)
    error -> {:failed, error, __STACKTRACE__}
  end

  @doc """
  The name of an exception and the function of SDMap that it comes from. Not
  its message: that may quote the code, which may hold a secret.

      iex> stacktrace = [{Map, :fetch!, 2, []}, {SdmapJavaArchive.Held, :read, 2, []}]
      iex> SdmapJavaArchive.Unreadable.place(%KeyError{}, stacktrace)
      "KeyError in SdmapJavaArchive.Held.read/2"
  """
  @spec place(Exception.t(), list()) :: String.t()
  def place(%name{}, stacktrace) do
    own = Enum.find(stacktrace, &match?("Elixir.Sdmap" <> _, Atom.to_string(elem(&1, 0))))

    case own do
      # Where no clause fits, the arguments stand in place of their number.
      {module, function, arity, _} ->
        arity = if is_list(arity), do: length(arity), else: arity
        "#{inspect(name)} in #{Exception.format_mfa(module, function, arity)}"

      nil ->
        inspect(name)
    end
  end

  # Those of the methods whose code alone makes the step fail, with where it fails:
  # none if that takes more runs than `left`. Each of the `open` is a part of the methods.
  defp failing([], _run, found, _left), do: found
  defp failing(_open, _run, _found, 0), do: %{}

  defp failing([methods | open], run, found, left) do
    case {run.(methods), methods, open} do
      # So the other half is what fails: it is not run as a whole.
      {{:ok, _result}, _, [{:half, [_, _ | _] = other} | open]} ->
        failing(halves(other) ++ open, run, found, left - 1)

      {{:ok, _result}, _, _} ->
        failing(whole(open), run, found, left - 1)

      {{:failed, error, stacktrace}, [method], _} ->
        found = Map.put(found, method, place(error, stacktrace))
        failing(whole(open), run, found, left - 1)

      _failed ->
        failing(halves(methods) ++ whole(open), run, found, left - 1)
    end
  end

  defp halves(methods) do
    {first, other} = Enum.split(methods, div(length(methods), 2))
    [first, {:half, other}]
  end

  defp whole([{:half, methods} | open]), do: [methods | open]
  defp whole(open), do: open

  defp with_code(%Element{type: "function", key: key} = e)
       when is_map_key(e.attributes, "control_flow"),
       do: [key]

  defp with_code(%Element{}), do: []
  defp with_code(class), do: for(m <- class.methods, is_map(m.control_flow), do: key(class, m))

  defp cut(items, cut?), do: Enum.map(items, &cut_in(&1, cut?))

  defp cut_in(%Element{} = e, cut?) do
    if with_code(e) != [] and cut?.(e.key),
      do: put_in(e.attributes["control_flow"], @cut),
      else: e
  end

  defp cut_in(class, cut?) do
    methods =
      Enum.map(class.methods, fn m ->
        if is_map(m.control_flow) and cut?.(key(class, m)), do: %{m | control_flow: @cut}, else: m
      end)

    %{class | methods: methods}
  end

  defp key(class, method), do: "#{class.name}##{method.name}#{method.descriptor}"
end
