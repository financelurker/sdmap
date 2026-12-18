# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCore.Query.Aspects do
  @moduledoc """
  Cross-cutting behaviour on the way of a chain, as rule 7 of the
  specification's "Following a chain" says: where a chain reaches a method
  or leaves code through a contract, the code that intercepts that place
  runs first, from the outside in, and is followed like any other code.

  What intercepts a place comes from `SdmSdk.Aspect.Index.resolve/2`, read
  through an `t:SdmSdk.Aspect.Index.access/0`, so that every reader
  (`SdmCore.Query.Index`, `SdmCore.Query.Scan`) applies the same rules:
  links to the place or to an element it is within, their `scope`, and
  that a call within one class does not pass a proxy
  (`SdmSdk.Aspect.Index.passes?/3`).
  """

  alias SdmSdk.Aspect.Index, as: Resolver
  alias SdmSdk.{Element, Link}

  @typedoc "A step of a chain: the link followed, the element reached, whether by dispatch."
  @type step :: {Link.t(), Element.t(), boolean()}

  @doc """
  The steps from `from`, each preceded by the code that intercepts the
  place it reaches: for a method, the links to it (and, where the step
  comes from a contract, those to the contract it offers with
  `side: "in"`); for a contract that code uses, those to the contract
  with `side: "out"`. Each is a step along its `intercepts` link to the
  code that runs (a method, or an interceptor's component), not by
  dispatch.
  """
  @spec around([step()], Element.t(), Resolver.access()) :: [step()]
  def around(steps, from, access) do
    Enum.flat_map(steps, fn {link, target, _} = step ->
      for(
        l <- interceptors(link, target, from, access),
        code = access.element.(l.from),
        code != nil,
        do: {l, code, false}
      ) ++ [step]
    end)
  end

  @doc """
  The `intercepts` links that run where a step along `link` from `from`
  reaches `target`, from the outside in.
  """
  @spec interceptors(Link.t(), Element.t(), Element.t(), Resolver.access()) :: [Link.t()]
  def interceptors(link, %Element{type: "method"} = target, from, access) do
    offered =
      if contract?(from),
        do: link.to |> then(&Resolver.resolve(access, &1)) |> side("in"),
        else: []

    caller = if from.type == "method", do: from.parent

    own =
      access
      |> Resolver.resolve(target.id)
      |> Enum.filter(&Resolver.passes?(&1, caller, target.parent))

    Resolver.outside_in(offered ++ own)
  end

  def interceptors(_link, %Element{} = target, from, access) do
    if contract?(target) and not contract?(from),
      do: access |> Resolver.resolve(target.id) |> side("out"),
      else: []
  end

  @doc """
  The steps with the callbacks that run where a step reads or writes data
  with a `lifecycle` (rule 8): those before the access in front of its
  step, the others after it, each a step along its `intercepts` link to
  the code that runs, as likely as the access itself.
  """
  @spec lifecycle([step()], Resolver.access()) :: [step()]
  def lifecycle(steps, access) do
    Enum.flat_map(steps, fn {link, _target, possible} = step ->
      {before, later} = Resolver.lifecycle(access, link)
      code(before, access, possible) ++ [step] ++ code(later, access, possible)
    end)
  end

  defp code(links, access, possible) do
    for l <- links, code = access.element.(l.from), code != nil, do: {l, code, possible}
  end

  defp side(links, side), do: Enum.filter(links, &(&1.attributes["side"] == side))

  defp contract?(%Element{type: type}), do: SdmSpec.Contract.concept(type) != nil
end
