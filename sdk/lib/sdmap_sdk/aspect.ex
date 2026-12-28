# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Aspect do
  @moduledoc """
  Helpers for cross-cutting behaviour (`spec/docs/data-model.md`,
  "Cross-cutting behaviour" and "Aspects"): code that runs at many places
  without being called there, recorded as `intercepts` links from the code
  that runs to each place where it runs.

  An interceptor that a framework provides, with no code in the map (such
  as Spring's transactions behind `@Transactional`), is a `component` with
  the fixed key `aspect <framework> <concern>` below the component
  `aspects` of the artifact. Every analyzer uses `framework_interceptors/3`
  for them, so that they get the same ids whichever analyzer comes first,
  and a component is never created twice.
  """

  alias SdmapSdk.{Element, Link}

  @phases ~w(before after_returning after_throwing after around)
  @mechanisms ~w(proxy weaving pipeline callback)
  @bindings ~w(annotation registration pattern global)
  @sides ~w(in out)
  @stages ~w(transport dispatch invocation handling)
  @proceeds ~w(possible never)

  @typedoc """
  An interceptor that a framework provides, as an analyzer found it:

    * `framework`: the analyzer's type, such as `spring`
    * `concern`: what it is for, such as `transaction` (see the spec's list
      of concerns)
    * `name`: the component's name, such as `Transactions`
    * `mechanism`: how it is attached (`proxy`, `weaving`, `pipeline` or
      `callback`), or `nil`
    * `of`: what it is for, if the framework has one interceptor for each,
      such as the type whose objects it validates; it ends the key
  """
  @type framework_interceptor :: %{
          required(:framework) => String.t(),
          required(:concern) => String.t(),
          required(:name) => String.t(),
          required(:mechanism) => String.t() | nil,
          optional(:of) => String.t()
        }

  @typedoc """
  Options of an `intercepts` link (see `intercepts/3`). `settings` holds
  the settings that hold for this place only, by the name of the framework
  or concern, such as `%{"transaction" => %{"propagation" => "requires_new"}}`.
  """
  @type option ::
          {:phase, String.t()}
          | {:mechanism, String.t()}
          | {:binding, String.t()}
          | {:side, String.t()}
          | {:stage, String.t()}
          | {:event, String.t() | [String.t()]}
          | {:pattern, String.t()}
          | {:order, integer()}
          | {:global, boolean()}
          | {:heuristic, boolean()}
          | {:proceeds, String.t()}
          | {:scope, %{String.t() => term()}}
          | {:settings, %{String.t() => term()}}

  @doc """
  The key of the aspects of an artifact.

      iex> SdmapSdk.Aspect.group_key()
      "aspects"
  """
  @spec group_key() :: String.t()
  def group_key, do: "aspects"

  @doc """
  The key of an interceptor that a framework provides.

      iex> SdmapSdk.Aspect.key("spring", "transaction")
      "aspect spring transaction"
  """
  @spec key(String.t(), String.t()) :: String.t()
  def key(framework, concern), do: "aspect " <> framework <> " " <> concern

  @doc """
  The id of the component of an interceptor that a framework provides, in
  the source of `artifact`.
  """
  @spec id(Element.t(), String.t(), String.t()) :: SdmapSpec.Id.t()
  def id(artifact, framework, concern),
    do: SdmapSpec.Id.element_id("component", artifact.source, key(framework, concern))

  @doc """
  Whether an element is an interceptor that a framework provides. It has no
  code in the map, but code of the application may intercept it in turn, such
  as the checks that run where the framework validates an object.

      iex> SdmapSdk.Aspect.provided?(SdmapSdk.Element.new("component", "app",
      ...>   SdmapSdk.Aspect.key("spring", "validation")))
      true
  """
  @spec provided?(Element.t() | nil) :: boolean()
  def provided?(%Element{type: "component", key: "aspect " <> _}), do: true
  def provided?(_element), do: false

  @doc """
  The components of `interceptors` that frameworks provide in an
  artifact, sorted by id. The component `aspects` of the artifact comes
  with them if the map (`by_id`, the elements so far) does not have it
  yet; a component that the map already has is not created again. No
  interceptors give nothing.
  """
  @spec framework_interceptors(Element.t(), [framework_interceptor()], %{
          String.t() => Element.t()
        }) :: [Element.t()]
  def framework_interceptors(_artifact, [], _by_id), do: []

  def framework_interceptors(artifact, interceptors, by_id) do
    group =
      Element.new("component", artifact.source, group_key(),
        name: "Aspects",
        parent: artifact.id,
        layers: ["aspects"],
        attributes: %{"framework" => "sdmap"}
      )

    components =
      for i <- interceptors do
        aspect =
          for {name, value} <- [{"mechanism", i.mechanism}, {"of", i[:of]}],
              value != nil,
              into: %{"concerns" => [i.concern]},
              do: {name, value}

        key = key(i.framework, i.concern)

        Element.new("component", artifact.source, if(i[:of], do: "#{key} #{i.of}", else: key),
          name: i.name,
          parent: group.id,
          layers: ["aspects"],
          attributes: %{"framework" => i.framework, "aspect" => aspect}
        )
      end

    [group | components]
    |> Enum.reject(&Map.has_key?(by_id, &1.id))
    |> Enum.uniq_by(& &1.id)
    |> Enum.sort_by(& &1.id)
  end

  @doc """
  The events of an `intercepts` link with `mechanism: callback` (its
  `event`, one name or a list), sorted; `[]` for a link without one.

      iex> SdmapSdk.Aspect.events(SdmapSdk.Aspect.intercepts("a", "b",
      ...>   mechanism: "callback", event: ["update", "persist"]))
      ["persist", "update"]
      iex> SdmapSdk.Aspect.events(SdmapSdk.Aspect.intercepts("a", "b",
      ...>   mechanism: "callback", event: "load"))
      ["load"]
  """
  @spec events(Link.t()) :: [String.t()]
  def events(%Link{attributes: %{"event" => events}}) when is_list(events), do: events
  def events(%Link{attributes: %{"event" => event}}) when is_binary(event), do: [event]
  def events(%Link{}), do: []

  @doc """
  An `intercepts` link from the code that runs (`from`, the id of a
  method or of an interceptor's component) to the place where it runs
  (`to`), with the attributes that `opts` give. Options that are `nil` or
  `false` are left out. `event` may be a list: it is sorted without
  duplicates, and a list of one name gives that name.

  Raises `ArgumentError` for a value that the specification does not
  allow, since that is an error of the analyzer.

      iex> link = SdmapSdk.Aspect.intercepts("a", "b", phase: "around", mechanism: "proxy",
      ...>   binding: "annotation", settings: %{"transaction" => %{"read_only" => true}})
      iex> link.attributes
      %{"binding" => "annotation", "mechanism" => "proxy", "phase" => "around",
        "transaction" => %{"read_only" => true}}
  """
  @spec intercepts(SdmapSpec.Id.t(), SdmapSpec.Id.t(), [option()]) :: Link.t()
  def intercepts(from, to, opts \\ []) do
    check!(:phase, opts[:phase], @phases)
    check!(:mechanism, opts[:mechanism], @mechanisms)
    check!(:binding, opts[:binding], @bindings)
    check!(:side, opts[:side], @sides)
    check!(:stage, opts[:stage], @stages)
    check!(:proceeds, opts[:proceeds], @proceeds)

    if opts[:event] && opts[:mechanism] != "callback",
      do: raise(ArgumentError, "an event needs mechanism callback")

    event = event(opts[:event])

    attributes =
      for {k, v} <- [
            {"phase", opts[:phase]},
            {"mechanism", opts[:mechanism]},
            {"binding", opts[:binding]},
            {"side", opts[:side]},
            {"stage", opts[:stage]},
            {"event", event},
            {"pattern", opts[:pattern]},
            {"order", opts[:order]},
            {"global", Keyword.get(opts, :global) && true},
            {"heuristic", Keyword.get(opts, :heuristic) && true},
            {"proceeds", opts[:proceeds]},
            {"scope", opts[:scope]}
          ],
          v != nil and v != false,
          into: Keyword.get(opts, :settings, %{}),
          do: {k, v}

    Link.new("intercepts", from, to, attributes)
  end

  # One event stays a name; a list is sorted without duplicates.
  defp event(events) when is_list(events) do
    case events |> Enum.uniq() |> Enum.sort() do
      [] -> nil
      [event] -> event
      events -> events
    end
  end

  defp event(event), do: event

  defp check!(_name, nil, _allowed), do: :ok

  defp check!(name, value, allowed) do
    if value not in allowed,
      do:
        raise(
          ArgumentError,
          "#{name} must be one of #{Enum.join(allowed, ", ")}, got: #{inspect(value)}"
        )

    :ok
  end
end
