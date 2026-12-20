# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.View do
  @moduledoc """
  The views of `sdmap query --view`: what a query sees of the map in a view.

  The views are those of the web map (`SdmapCore.Build.views/3`): the
  configuration's `views`, or without them `augmented` (all abstractions)
  and `code` (none). Without `--view`, a query uses the first one, as the
  web map does.

  A view shows two things:

    1. The map projected onto the view, exactly as the web map projects it
       (`SdmapUml.View.project/3`): elements outside the view's layers are
       left out, and a selected abstraction (a Spring bean) shadows the
       element it represents (its class) and that element's members.
    2. Of the code, only what other code may use: a type or member that
       has `access` attributes is shown only if it is `public` or
       `protected` (or a method that runs as cross-cutting behaviour, the
       `from` of an `intercepts` link, such as a package-private JPA
       callback), is neither `synthetic` nor a `bridge` method, and its
       type is shown. Lambdas are private synthetic methods and drop out
       with that. Elements without `access` (artifacts, packages,
       contracts, tables) are shown if their parent is.

  Links are kept where both ends are shown. A call into a hidden
  synthetic method (a lambda, a bridge) is followed through it, as the
  sequence diagrams inline them: the caller calls what the synthetic
  method calls, so the calls of `chain` and `links` do not break off
  there. The result is sorted like the projection, so it does not depend
  on the order of the input.
  """

  alias SdmapSdk.{Element, Link}

  @typedoc "A resolved view, as `SdmapCore.Build.views/3` gives it."
  @type t :: SdmapSdk.Output.Input.view()

  @shown ["public", "protected"]
  @hidden ["synthetic", "bridge"]

  @doc """
  The view named `name` among `views`, or the first one without a name.
  `{:error, message}` for a name that is not one of them.
  """
  @spec select([t()], String.t() | nil) :: {:ok, t()} | {:error, String.t()}
  def select([first | _], nil), do: {:ok, first}

  def select(views, name) do
    case Enum.find(views, &(&1.name == name)) do
      nil -> {:error, "--view must be one of #{Enum.map_join(views, ", ", & &1.name)}"}
      view -> {:ok, view}
    end
  end

  @doc "The elements and links that a query sees in `view`."
  @spec project([Element.t()], [Link.t()], t()) :: {[Element.t()], [Link.t()]}
  def project(elements, links, view) do
    {elements, links, _shadows} = project_with_shadows(elements, links, view)
    {elements, links}
  end

  @doc """
  As `project/3`, and in addition the elements that the view shadows (see
  `SdmapUml.View.project_with_shadows/3`): what shows a method of a bean's
  class in `chain`.
  """
  @spec project_with_shadows([Element.t()], [Link.t()], t()) ::
          {[Element.t()], [Link.t()], %{String.t() => String.t()}}
  def project_with_shadows(elements, links, view) do
    {elements, links, shadows} = SdmapUml.View.project_with_shadows(elements, links, view)
    by_id = Map.new(elements, &{&1.id, &1})
    runs = for %Link{type: "intercepts", from: from} <- links, into: MapSet.new(), do: from
    usable? = &usable?(&1, runs)
    {shown, _memo} = Enum.reduce(elements, {MapSet.new(), %{}}, &mark(&1, by_id, usable?, &2))

    kept? = &MapSet.member?(shown, &1)
    synthetic = for e <- elements, not kept?.(e.id), synthetic?(e), into: MapSet.new(), do: e.id
    calls = for %Link{type: "calls"} = l <- links, into: %{}, do: {l.from, []}

    calls =
      Enum.reduce(links, calls, fn
        %Link{type: "calls"} = l, acc -> Map.update!(acc, l.from, &[l.to | &1])
        _l, acc -> acc
      end)

    through =
      for %Link{type: "calls", from: from, to: to} = l <- links,
          kept?.(from),
          MapSet.member?(synthetic, to),
          target <- reached([to], calls, synthetic, kept?, MapSet.new([to]), []),
          target != from,
          do: %{l | to: target}

    links =
      (Enum.filter(links, &(kept?.(&1.from) and kept?.(&1.to))) ++ through)
      |> Enum.sort_by(&Link.sort_key/1)
      |> Enum.dedup_by(&Link.sort_key/1)

    {Enum.filter(elements, &kept?.(&1.id)), links, shadows}
  end

  # The shown methods that hidden synthetic methods lead to by calls.
  defp reached([], _calls, _synthetic, _kept?, _seen, found), do: found

  defp reached([id | rest], calls, synthetic, kept?, seen, found) do
    next = Map.get(calls, id, [])
    found = Enum.filter(next, kept?) ++ found

    more =
      Enum.filter(next, &(MapSet.member?(synthetic, &1) and not MapSet.member?(seen, &1)))

    reached(more ++ rest, calls, synthetic, kept?, Enum.into(more, seen), found)
  end

  defp synthetic?(%Element{attributes: %{"access" => access}}) when is_list(access),
    do: Enum.any?(access, &(&1 in @hidden))

  defp synthetic?(_element), do: false

  defp mark(e, by_id, usable?, {shown, memo}) do
    {yes, memo} = shown?(e, by_id, usable?, memo)
    {if(yes, do: MapSet.put(shown, e.id), else: shown), memo}
  end

  # Whether an element is shown: it is usable itself and so is its parent.
  # A parent outside the projection (a container left out) does not hide it.
  defp shown?(nil, _by_id, _usable?, memo), do: {true, memo}

  defp shown?(e, by_id, usable?, memo) do
    case Map.fetch(memo, e.id) do
      {:ok, yes} ->
        {yes, memo}

      :error ->
        {parent, memo} = shown?(e.parent && by_id[e.parent], by_id, usable?, memo)
        yes = parent and usable?.(e)
        {yes, Map.put(memo, e.id, yes)}
    end
  end

  defp usable?(%Element{id: id, attributes: %{"access" => access}}, runs) when is_list(access),
    do:
      (Enum.any?(access, &(&1 in @shown)) or MapSet.member?(runs, id)) and
        not Enum.any?(access, &(&1 in @hidden))

  defp usable?(_element, _runs), do: true
end
