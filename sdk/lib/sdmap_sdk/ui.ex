# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Ui do
  @moduledoc """
  Helpers for user interfaces (`spec/docs/data-model.md`, "User
  interfaces"): the elements `screen`, `area` and `ui_element`, the
  contract `interaction`, and the links `offers`, `includes` and
  `leads_to`, with the keys, attributes and orders that the specification
  defines.

  Every analyzer and dialect that finds a part of a user interface builds
  it with these helpers, so that the same thing gets the same id whichever
  analyzer comes first: ids derive only from type, source and key
  (`SdmapSdk.Element.new/4`), and keys only from what the source declares,
  never from the order in which it was read. `contribute/4` then leaves out
  what the map already has, merges what one contribution has twice, and
  turns what is new about an existing element into an enrichment.

  Everything here is a pure function, and every list it returns is sorted,
  whatever order its input lists are in.
  """

  alias SdmapSdk.{Diagnostic, Element, Enrichment, Link}
  alias SdmapSpec.Contract

  @layer "ui"
  @word ~r/^[a-z][a-z0-9_]*$/
  @hint_keys ~w(event target swap)
  @script_name ~r/^[A-Za-z_$][A-Za-z0-9_$]*(\.[A-Za-z_$][A-Za-z0-9_$]*)*$/

  @typedoc """
  The members of the attribute `ui` as an analyzer found them; `nil`
  members are left out:

    * `kind`: what it is, such as `page`, `form` or `button` (required)
    * `label`: a constant label; never one that the code computes
    * `label_key`: the message key of its label
    * `source_order`: its rank among the children of its parent, from 0
      (see `siblings/1`)
    * `location`: where it is declared (see `location/3`)
    * `conditional`, `repeated`: `true` if so; `false` is left out
  """
  @type ui :: %{
          required(:kind) => String.t(),
          optional(:label) => String.t() | nil,
          optional(:label_key) => String.t() | nil,
          optional(:source_order) => non_neg_integer() | nil,
          optional(:location) => map() | nil,
          optional(:conditional) => boolean() | nil,
          optional(:repeated) => boolean() | nil
        }

  @typedoc """
  How an element starts an interaction it offers, as the attributes of
  the `offers` link: `"event"`, the event that starts it, such as
  `click`, `submit` or `change`; `"target"`, where the answer is shown,
  as written (such as htmx's `hx-target`, `#visits`); `"swap"`, how it is
  shown (such as htmx's `hx-swap`, `outerHTML`). Constant texts from the
  source, never code. Other keys are left out.
  """
  @type hints :: %{optional(String.t()) => String.t()}

  @typedoc """
  A child of a screen or area as `siblings/1` takes it, in source order:
  its `kind` and its most stable `name` (an id, a name, a field binding or
  a constant label), or `nil` if it has none.
  """
  @type sibling :: {kind :: String.t(), name :: String.t() | nil}

  @doc "The layer of user interfaces: `ui`."
  @spec layer() :: String.t()
  def layer, do: @layer

  ## Keys and names

  @doc """
  The local name of an element of a screen or area: its kind and its name,
  such as `button save`, or without a name its kind and its rank among the
  siblings of the same kind, from 1, such as `button 2`.

      iex> SdmapSdk.Ui.local_name("button", "save")
      "button save"
      iex> SdmapSdk.Ui.local_name("button", 2)
      "button 2"
  """
  @spec local_name(String.t(), String.t() | pos_integer()) :: String.t()
  def local_name(kind, name_or_rank) do
    check_word!(kind, "kind")
    "#{kind} #{name_or_rank}"
  end

  @doc """
  The local names and source orders of the children of one screen or
  area, given in source order: `{local name, source_order}` for each, in
  the same order.

  A child with a name is `kind name`; one without is `kind rank`, its rank
  among all siblings of the same kind, from 1. If siblings would have the
  same local name, the first keeps it, and each later one gets its number
  among the siblings of that name, from 2, in parentheses, such as
  `button save (2)`; if that is taken already, the next free number. A
  new sibling of another name or kind thus changes no local name. The
  result depends only on the list, so every analyzer that sees the same
  children arrives at the same keys.

      iex> SdmapSdk.Ui.siblings([{"field", "lastName"}, {"button", nil}, {"button", "save"}, {"button", "save"}])
      [{"field lastName", 0}, {"button 1", 1}, {"button save", 2}, {"button save (2)", 3}]
  """
  @spec siblings([sibling()]) :: [{String.t(), non_neg_integer()}]
  def siblings(children) do
    {ranked, _} =
      Enum.map_reduce(children, %{}, fn {kind, name}, counts ->
        rank = Map.get(counts, kind, 0) + 1
        base = if name in [nil, ""], do: local_name(kind, rank), else: local_name(kind, name)
        {base, Map.put(counts, kind, rank)}
      end)

    {names, _} =
      Enum.map_reduce(ranked, {MapSet.new(), %{}}, fn base, {taken, seen} ->
        count = Map.get(seen, base, 0) + 1

        chosen =
          if MapSet.member?(taken, base),
            do: unique(base, max(count, 2), taken),
            else: base

        {chosen, {MapSet.put(taken, chosen), Map.put(seen, base, count)}}
      end)

    Enum.with_index(names)
  end

  defp unique(base, number, taken) do
    Stream.iterate(number, &(&1 + 1))
    |> Stream.map(&"#{base} (#{&1})")
    |> Enum.find(&(not MapSet.member?(taken, &1)))
  end

  @doc """
  The key of an area or UI element: the key of its screen or area, ` > `
  and its local name.

      iex> SdmapSdk.Ui.child_key("templates/owners/edit.html", "form owner")
      "templates/owners/edit.html > form owner"
  """
  @spec child_key(String.t(), String.t()) :: String.t()
  def child_key(parent_key, local_name), do: parent_key <> " > " <> local_name

  @doc """
  The address of an interaction of the technology `web` that sends no
  request and is handled by a script in the browser: `script` and the
  name of the function it calls, as written, a dotted path of names (see
  `spec/docs/technologies/web.md`). Raises `ArgumentError` for another
  name.

      iex> SdmapSdk.Ui.script_address("owners.remove")
      "script owners.remove"
  """
  @spec script_address(String.t()) :: String.t()
  def script_address(function) do
    unless is_binary(function) and Regex.match?(@script_name, function),
      do: raise(ArgumentError, "not a dotted path of names: #{inspect(function)}")

    "script " <> function
  end

  @doc """
  The address of such an interaction whose function a script of the page
  itself declares: `script`, the name, `in` and the key of the file that
  declares it (see `spec/docs/technologies/web.md`). Raises
  `ArgumentError` for another name or an empty file.

      iex> SdmapSdk.Ui.script_address("confirmDelete", "templates/owners/ownerDetails.html")
      "script confirmDelete in templates/owners/ownerDetails.html"
  """
  @spec script_address(String.t(), String.t()) :: String.t()
  def script_address(function, file) do
    unless is_binary(file) and String.trim(file) != "",
      do: raise(ArgumentError, "not a file: #{inspect(file)}")

    script_address(function) <> " in " <> file
  end

  @doc """
  Whether `address` is the address of an interaction that a script
  handles in the browser (`script_address/1`, `script_address/2`).

      iex> SdmapSdk.Ui.script_address?("script confirmDelete")
      true
      iex> SdmapSdk.Ui.script_address?("script confirmDelete in templates/vets/vetList.html")
      true
      iex> SdmapSdk.Ui.script_address?("GET /owners")
      false
  """
  @spec script_address?(String.t()) :: boolean()
  def script_address?("script " <> rest) do
    function = rest |> String.split(" in ", parts: 2) |> hd()
    Regex.match?(@script_name, function)
  end

  def script_address?(_address), do: false

  ## Attributes

  @doc """
  The attribute `ui`: string keys, `nil` and `false` members left out.
  Raises `ArgumentError` if `kind` is not a word (`^[a-z][a-z0-9_]*$`).

      iex> SdmapSdk.Ui.ui(%{kind: "button", label: "Save", conditional: false, label_key: nil})
      %{"kind" => "button", "label" => "Save"}
  """
  @spec ui(ui()) :: map()
  def ui(%{kind: kind} = members) do
    check_word!(kind, "kind")

    for {k, v} <- members, v not in [nil, false], into: %{}, do: {Atom.to_string(k), v}
  end

  @doc """
  Where an element is declared: `path` in the artifact, `line` and
  `column` from 1.

      iex> SdmapSdk.Ui.location("templates/a.html", 3, 5)
      %{"path" => "templates/a.html", "line" => 3, "column" => 5}
  """
  @spec location(String.t(), pos_integer(), pos_integer()) :: map()
  def location(path, line, column), do: %{"path" => path, "line" => line, "column" => column}

  @doc """
  The entries of the attribute `embedded_code` (string keys, as the
  specification defines them), without repeats and sorted by `path`,
  `offset`, then `kind`.
  """
  @spec embedded_code([map()]) :: [map()]
  def embedded_code(entries),
    do: entries |> Enum.uniq() |> Enum.sort_by(&{&1["path"], &1["offset"], &1["kind"], &1})

  @doc """
  A diagnostic of a screen or area: `code` (a word, such as
  `unresolved_address`), the `analyzer` that reports it, and the options
  `:path`, `:line`, `:column` and `:detail` (`nil` left out). The detail is
  a short constant text as written, never code or a configuration value.

      iex> SdmapSdk.Ui.diagnostic("script_not_analyzed", "html", line: 4, path: "a.html")
      %{"code" => "script_not_analyzed", "analyzer" => "html", "path" => "a.html", "line" => 4}
  """
  @spec diagnostic(String.t(), String.t(), keyword()) :: map()
  def diagnostic(code, analyzer, opts \\ []) do
    check_word!(code, "code")

    for {k, v} <-
          [code: code, analyzer: analyzer] ++ Keyword.take(opts, ~w(path line column detail)a),
        v != nil,
        into: %{},
        do: {Atom.to_string(k), v}
  end

  @doc """
  The entries of the attribute `diagnostics`, without repeats and sorted
  by `path`, `line`, `column`, `code`, `analyzer`, then `detail`.
  """
  @spec diagnostics([map()]) :: [map()]
  def diagnostics(entries), do: entries |> Enum.uniq() |> Enum.sort_by(&diagnostic_key/1)

  defp diagnostic_key(d) do
    {d["path"] || "", d["line"] || 0, d["column"] || 0, d["code"], d["analyzer"],
     d["detail"] || ""}
  end

  @doc """
  A feedback entry of an outcome: `kind` (such as `message` or
  `validation`) and the options `:side` (`"frontend"` or `"backend"`),
  `:text` (a constant text), `:key` (a message key) and `:heuristic`.

      iex> SdmapSdk.Ui.feedback("validation", side: "backend", heuristic: true)
      %{"kind" => "validation", "side" => "backend", "heuristic" => true}
  """
  @spec feedback(String.t(), keyword()) :: map()
  def feedback(kind, opts \\ []) do
    check_word!(kind, "feedback kind")

    for {k, v} <- [kind: kind] ++ Keyword.take(opts, ~w(side text key heuristic)a),
        v not in [nil, false],
        into: %{},
        do: {Atom.to_string(k), v}
  end

  @doc """
  An outcome of an interaction: its `name` (`ok`, `error`, `cancelled` or
  another word) and the options `:feedback` (a list of `feedback/2`) and
  `:heuristic`.

      iex> SdmapSdk.Ui.outcome("ok")
      %{"name" => "ok"}
  """
  @spec outcome(String.t(), keyword()) :: map()
  def outcome(name, opts \\ []) do
    check_word!(name, "outcome name")
    feedback = opts |> Keyword.get(:feedback, []) |> sort_feedback()

    %{"name" => name}
    |> put_if(feedback != [], "feedback", feedback)
    |> put_if(Keyword.get(opts, :heuristic, false), "heuristic", true)
  end

  @doc """
  The attribute `outcomes`: sorted by name, each name once. Outcomes with
  the same name are merged: their feedback is joined and sorted, and the
  outcome is heuristic only if all of them are.
  """
  @spec outcomes([map()]) :: [map()]
  def outcomes(outcomes) do
    outcomes
    |> Enum.group_by(& &1["name"])
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {name, same} ->
      feedback = same |> Enum.flat_map(&Map.get(&1, "feedback", [])) |> sort_feedback()

      %{"name" => name}
      |> put_if(feedback != [], "feedback", feedback)
      |> put_if(Enum.all?(same, &(&1["heuristic"] == true)), "heuristic", true)
    end)
  end

  defp sort_feedback(feedback) do
    feedback
    |> Enum.uniq()
    |> Enum.sort_by(&{&1["kind"], &1["side"] || "", &1["key"] || "", &1["text"] || "", &1})
  end

  ## Elements

  @doc """
  A screen of `artifact`, with the key that its analyzer defines (for a
  screen that one document describes, the document's path, such as
  `templates/owners/ownerDetails.html`). Options: `:name` (defaults to the
  label or the key) and `:attributes`, further attributes such as
  `embedded_code` and `diagnostics`.
  """
  @spec screen(Element.t(), String.t(), ui(), keyword()) :: Element.t()
  def screen(artifact, key, ui, opts \\ []),
    do: structure("screen", artifact.source, key, artifact.id, ui, opts)

  @doc """
  An area of a screen or area `parent`, with its local name (see
  `local_name/2`), such as `form owner`. Options as for `screen/4`.
  """
  @spec area(Element.t(), String.t(), ui(), keyword()) :: Element.t()
  def area(parent, local_name, ui, opts \\ []),
    do: structure("area", parent.source, child_key(parent.key, local_name), parent.id, ui, opts)

  @doc """
  A shared area, which several screens `include` (see `includes/3`): its
  key is the path of the file that defines it, ` > ` and its name, such as
  `templates/fragments/layout.html > nav`, and its parent is the artifact.
  Options as for `screen/4`.
  """
  @spec shared_area(Element.t(), String.t(), String.t(), ui(), keyword()) :: Element.t()
  def shared_area(artifact, path, name, ui, opts \\ []),
    do: structure("area", artifact.source, child_key(path, name), artifact.id, ui, opts)

  @doc """
  A UI element of a screen or area `parent`, with its local name, such as
  `button save`. Options as for `screen/4`.
  """
  @spec ui_element(Element.t(), String.t(), ui(), keyword()) :: Element.t()
  def ui_element(parent, local_name, ui, opts \\ []),
    do:
      structure(
        "ui_element",
        parent.source,
        child_key(parent.key, local_name),
        parent.id,
        ui,
        opts
      )

  defp structure(type, source, key, parent, ui, opts) do
    ui = ui(ui)

    attributes =
      opts
      |> Keyword.get(:attributes, %{})
      |> Map.put("ui", ui)
      |> sort_lists()

    Element.new(type, source, key,
      name: Keyword.get(opts, :name) || ui["label"] || key,
      parent: parent,
      layers: [@layer],
      attributes: attributes
    )
  end

  @doc """
  The interaction that `technology` (such as `web`) defines by `namespace`
  (the application, or `nil` if unknown) and `address` (for `web`, the
  canonical HTTP address of the request it sends), in `artifact`.

  Its key is the contract key (`SdmapSpec.Contract.key/3`) and its attribute
  `contract` has the concept `interaction`, so its contract id is the same
  in every map. Options: `:name` (defaults to the address), `:outcomes`
  (see `outcome/2`) and `:attributes`.
  """
  @spec interaction(Element.t(), String.t(), String.t() | nil, String.t(), keyword()) ::
          Element.t()
  def interaction(artifact, technology, namespace, address, opts \\ []) do
    namespace = Contract.namespace(namespace)

    attributes =
      opts
      |> Keyword.get(:attributes, %{})
      |> Map.put("contract", Contract.attribute("interaction", technology, namespace, address))
      |> then(fn a ->
        case Keyword.get(opts, :outcomes, []) do
          [] -> a
          outcomes -> Map.put(a, "outcomes", outcomes(outcomes))
        end
      end)

    Element.new("interaction", artifact.source, Contract.key(technology, namespace, address),
      name: Keyword.get(opts, :name) || address,
      parent: artifact.id,
      layers: [@layer],
      attributes: attributes
    )
  end

  ## Links

  @doc """
  An `offers` link: `from` (a screen, area, UI element or method) offers
  `interaction`. Options: `:hints` (`t:hints/0`; empty values and other
  keys are left out, texts are cut to 200 characters) and `:heuristic`.

      iex> SdmapSdk.Ui.offers("e", "i", hints: %{"event" => "click", "x" => "y"}).attributes
      %{"event" => "click"}
  """
  @spec offers(Element.t() | SdmapSpec.Id.t(), Element.t() | SdmapSpec.Id.t(), keyword()) ::
          Link.t()
  def offers(from, interaction, opts \\ []) do
    attributes =
      for {key, value} <- Keyword.get(opts, :hints, %{}),
          key in @hint_keys,
          is_binary(value),
          value = String.slice(String.trim(value), 0, 200),
          value != "",
          into: %{},
          do: {key, value}

    Link.new(
      "offers",
      id(from),
      id(interaction),
      put_if(attributes, Keyword.get(opts, :heuristic, false), "heuristic", true)
    )
  end

  @doc """
  An `includes` link: the screen or area `from` shows the shared `area`.
  Option `:conditional`: `true` if it is shown only under a condition.
  """
  @spec includes(Element.t() | SdmapSpec.Id.t(), Element.t() | SdmapSpec.Id.t(), keyword()) ::
          Link.t()
  def includes(from, area, opts \\ []) do
    attributes = put_if(%{}, Keyword.get(opts, :conditional, false), "conditional", true)
    Link.new("includes", id(from), id(area), attributes)
  end

  @doc """
  A `leads_to` link: after `interaction` ends with one of `outcomes`
  (names, sorted and deduplicated here), a human is on the screen or area
  `state`. Option `:heuristic`: `true` if it is inferred, such as from a
  redirect.
  """
  @spec leads_to(
          Element.t() | SdmapSpec.Id.t(),
          Element.t() | SdmapSpec.Id.t(),
          [String.t()],
          keyword()
        ) ::
          Link.t()
  def leads_to(interaction, state, outcomes, opts \\ []) do
    Enum.each(outcomes, &check_word!(&1, "outcome name"))

    attributes =
      %{"outcomes" => outcomes |> Enum.uniq() |> Enum.sort()}
      |> put_if(Keyword.get(opts, :heuristic, false), "heuristic", true)

    Link.new("leads_to", id(interaction), id(state), attributes)
  end

  @doc """
  A `presents` link: the screen, area or UI element `from` shows, edits
  or shows the validation errors of fields of the class or data type
  `to`. Options `:shows`, `:edits`, `:errors` (field paths, sorted and
  deduplicated here; empty lists are left out), `:object_errors` (`"all"`
  or `"global"`: the errors of the object as a whole) and `:heuristic`.

      iex> SdmapSdk.Ui.presents("a", "b", edits: ["lastName"], shows: ["b", "a", "b"]).attributes
      %{"edits" => ["lastName"], "shows" => ["a", "b"]}
  """
  @spec presents(Element.t() | SdmapSpec.Id.t(), Element.t() | SdmapSpec.Id.t(), keyword()) ::
          Link.t()
  def presents(from, to, opts \\ []) do
    attributes =
      for key <- [:shows, :edits, :errors],
          paths = opts |> Keyword.get(key, []) |> Enum.uniq() |> Enum.sort(),
          paths != [],
          into: %{},
          do: {Atom.to_string(key), paths}

    object_errors = Keyword.get(opts, :object_errors)

    if object_errors not in [nil, "all", "global"],
      do: raise(ArgumentError, "object_errors must be \"all\" or \"global\"")

    attributes =
      attributes
      |> put_if(object_errors != nil, "object_errors", object_errors)
      |> put_if(Keyword.get(opts, :heuristic, false), "heuristic", true)

    Link.new("presents", id(from), id(to), attributes)
  end

  @doc """
  A `carries` link from an interaction: it takes (`:input`) or gives
  (`:output`) fields of the class or data type `to`, as sorted field
  paths; an empty list stands for the object as a whole. Options
  `:input`, `:output` (`nil` leaves the member out; at least one is
  needed, `:input` is `[]` if both are `nil`), `:name` and `:heuristic`.

      iex> SdmapSdk.Ui.carries("i", "c", input: ["b", "a"], name: "owner").attributes
      %{"input" => ["a", "b"], "name" => "owner"}
  """
  @spec carries(Element.t() | SdmapSpec.Id.t(), Element.t() | SdmapSpec.Id.t(), keyword()) ::
          Link.t()
  def carries(interaction, to, opts \\ []) do
    input = Keyword.get(opts, :input)
    output = Keyword.get(opts, :output)
    input = if input == nil and output == nil, do: [], else: input

    attributes =
      [{"input", input}, {"output", output}]
      |> Enum.reject(&(elem(&1, 1) == nil))
      |> Map.new(fn {k, v} -> {k, paths(v)} end)
      |> put_if(Keyword.get(opts, :name) != nil, "name", Keyword.get(opts, :name))
      |> put_if(Keyword.get(opts, :heuristic, false), "heuristic", true)

    Link.new("carries", id(interaction), id(to), attributes)
  end

  @doc """
  The `presents` and `carries` links among `links` joined by their ends:
  their field lists are joined, sorted and deduplicated (an empty list,
  which stands for the whole object, wins), a `name` is the
  smallest one given, and a link is heuristic if any of the joined ones
  is. Other links are returned as they are. The result is sorted.
  """
  @spec join_information([Link.t()]) :: [Link.t()]
  def join_information(links) do
    {information, other} = Enum.split_with(links, &(&1.type in ["presents", "carries"]))

    joined =
      information
      |> Enum.group_by(&Link.sort_key/1)
      |> Enum.map(fn {{from, type, to}, same} ->
        Link.new(type, from, to, join_attributes(Enum.map(same, & &1.attributes)))
      end)

    Enum.sort_by(other ++ joined, &{Link.sort_key(&1), &1.attributes})
  end

  defp join_attributes(list) do
    lists =
      for key <- ~w(shows edits errors input output),
          values = for(a <- list, Map.has_key?(a, key), do: a[key]),
          values != [],
          into: %{},
          do: {key, if([] in values, do: [], else: values |> Enum.concat() |> paths())}

    names = for a <- list, a["name"] != nil, do: a["name"]

    # All errors of the object include its global ones.
    object_errors =
      list |> Enum.map(& &1["object_errors"]) |> Enum.reject(&is_nil/1) |> Enum.min(fn -> nil end)

    lists
    |> put_if(names != [], "name", Enum.min(names, fn -> nil end))
    |> put_if(object_errors != nil, "object_errors", object_errors)
    |> put_if(Enum.any?(list, &(&1["heuristic"] == true)), "heuristic", true)
  end

  defp paths(list), do: list |> Enum.uniq() |> Enum.sort()

  ## Contributions

  @doc """
  What a contribution adds to the map, given the user interface elements
  and links an analyzer built, `by_id` (the elements of the map so far,
  by id) and `existing` (the links of the map so far):
  `{elements, links, enrichments, warnings}`, each sorted.

    * An element that the map does not have is new. If the list has it
      more than once, the copies are merged: layers are joined, the lists
      `embedded_code` and `diagnostics` are joined and sorted, `outcomes`
      are merged by name (`outcomes/1`), maps such as `ui` are merged by
      member. Where the copies disagree (name, parent, or a value), the
      smallest value in Erlang term order wins, so that the result does
      not depend on the order of the list, and a warning
      `:conflicting_ui_element` is reported.
    * An element that the map already has is not created again. Layers
      and attributes it does not have yet, and entries of `diagnostics`
      it does not have yet, become an `SdmapSdk.Enrichment`. Another
      attribute that it has with another value cannot be changed; a
      warning `:conflicting_ui_element` is reported.
    * A link that the map already has, with the same attributes, is left
      out. Links that the list has twice are kept once; where their
      attributes differ, they are merged as above.
  """
  @spec contribute([Element.t()], [Link.t()], %{SdmapSpec.Id.t() => Element.t()}, [Link.t()]) ::
          {[Element.t()], [Link.t()], [Enrichment.t()], [Diagnostic.t()]}
  def contribute(elements, links, by_id, existing) do
    {merged, merge_warnings} =
      elements
      |> Enum.group_by(& &1.id)
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map_reduce([], fn {id, copies}, warnings ->
        {element, conflicts} = merge_elements(copies)
        {element, warnings ++ conflict_warnings(id, conflicts)}
      end)

    {new, old} = Enum.split_with(merged, &(not Map.has_key?(by_id, &1.id)))

    {enrichments, enrich_warnings} =
      old
      |> Enum.map(&enrichment(by_id[&1.id], &1))
      |> Enum.unzip()

    existing_links = MapSet.new(existing, &{Link.sort_key(&1), &1.attributes})

    {links, link_warnings} =
      links
      |> Enum.group_by(&Link.sort_key/1)
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map_reduce([], fn {{from, type, to}, copies}, warnings ->
        {attributes, conflicts} = merge_maps(Enum.map(copies, & &1.attributes))
        link = Link.new(type, from, to, attributes)
        {link, warnings ++ conflict_warnings("#{type} #{from} #{to}", conflicts)}
      end)

    links =
      Enum.reject(links, &MapSet.member?(existing_links, {Link.sort_key(&1), &1.attributes}))

    warnings =
      (merge_warnings ++ List.flatten(enrich_warnings) ++ link_warnings)
      |> Enum.uniq()
      |> Enum.sort_by(&{&1.location, &1.message})

    {new, links, Enum.reject(enrichments, &is_nil/1), warnings}
  end

  defp merge_elements([one]), do: {one, []}

  defp merge_elements(copies) do
    [first | _] = copies
    {name, c1} = pick(Enum.map(copies, & &1.name), "name")
    {parent, c2} = pick(Enum.map(copies, & &1.parent), "parent")
    {attributes, c3} = merge_maps(Enum.map(copies, & &1.attributes))
    layers = copies |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()

    {%{first | name: name, parent: parent, layers: layers, attributes: attributes},
     c1 ++ c2 ++ c3}
  end

  defp pick(values, what) do
    case Enum.uniq(values) do
      [one] -> {one, []}
      many -> {Enum.min(many), [what]}
    end
  end

  # Merges attribute maps key by key; returns the names of the keys whose
  # values disagree.
  defp merge_maps(maps) do
    maps
    |> Enum.flat_map(&Map.to_list/1)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map_reduce([], fn {key, values}, conflicts ->
      {value, c} = merge_value(key, Enum.uniq(values))
      {{key, value}, conflicts ++ c}
    end)
    |> then(fn {pairs, conflicts} -> {Map.new(pairs), Enum.sort(conflicts)} end)
  end

  defp merge_value(_key, [one]), do: {one, []}
  defp merge_value("embedded_code", lists), do: {embedded_code(Enum.concat(lists)), []}
  defp merge_value("diagnostics", lists), do: {diagnostics(Enum.concat(lists)), []}
  defp merge_value("outcomes", lists), do: {outcomes(Enum.concat(lists)), []}

  defp merge_value(key, values) do
    if Enum.all?(values, &is_map/1) do
      {merged, conflicts} = merge_maps(values)
      {merged, Enum.map(conflicts, &"#{key}.#{&1}")}
    else
      {Enum.min(values), [key]}
    end
  end

  defp enrichment(existing, element) do
    layers = element.layers -- existing.layers

    new =
      element.attributes
      |> Map.drop(Map.keys(existing.attributes))
      |> put_new_diagnostics(existing.attributes, element.attributes)

    conflicts =
      for {k, v} <- element.attributes,
          k != "diagnostics",
          Map.has_key?(existing.attributes, k),
          existing.attributes[k] != v,
          do: k

    enrichment =
      if layers == [] and new == %{},
        do: nil,
        else: Enrichment.new(element.id, layers: layers, attributes: new)

    {enrichment, conflict_warnings(element.id, Enum.sort(conflicts))}
  end

  # Diagnostics that the element has not yet are added (see
  # `SdmapSdk.Enrichment`).
  defp put_new_diagnostics(new, %{"diagnostics" => old}, %{"diagnostics" => found}) do
    case found -- old do
      [] -> new
      more -> Map.put(new, "diagnostics", diagnostics(more))
    end
  end

  defp put_new_diagnostics(new, _existing, _element), do: new

  defp conflict_warnings(_what, []), do: []

  defp conflict_warnings(what, conflicts) do
    [
      Diagnostic.warning(
        :conflicting_ui_element,
        "Analyzers disagree about #{Enum.join(conflicts, ", ")}; the smallest value is kept",
        %{"element" => what}
      )
    ]
  end

  ## Helpers

  defp sort_lists(attributes) do
    attributes
    |> update_present("embedded_code", &embedded_code/1)
    |> update_present("diagnostics", &diagnostics/1)
  end

  defp update_present(map, key, fun) do
    case map do
      %{^key => []} -> Map.delete(map, key)
      %{^key => list} -> Map.put(map, key, fun.(list))
      _ -> map
    end
  end

  defp put_if(map, true, key, value), do: Map.put(map, key, value)
  defp put_if(map, _, _key, _value), do: map

  defp id(%Element{id: id}), do: id
  defp id(id) when is_binary(id), do: id

  defp check_word!(word, what) do
    unless is_binary(word) and Regex.match?(@word, word),
      do: raise(ArgumentError, "#{what} must match ^[a-z][a-z0-9_]*$, got: #{inspect(word)}")

    :ok
  end
end
