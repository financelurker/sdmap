# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Ui do
  @moduledoc """
  The user interfaces of a map (see the specification's "User interfaces"),
  grouped for documents: screens and shared areas, their structure and
  diagnostics, the interactions they offer and the flow between them.

  The model knows only the element and link types of the specification
  (`screen`, `area`, `ui_element`, `interaction`, `offers`, `requests`,
  `includes`, `leads_to`, `exposes`, `matches`), never a technology, so it
  shows whatever analyzers recognized.

  ## Groups

  A **group** is one part of the interface of an artifact: the screens and
  shared areas (areas whose parent is not a screen or area) whose keys
  share a folder, such as `templates/owners`. A key without a folder
  belongs to the group `(top level)`. Groups keep the flow of a large
  interface readable: each has a flow of its own.

  ## Flow of a group

  The **states** are the group's members, each shared area that one of
  its screens `includes` (once, however many screens include it, as in
  variant A of design 7), and each screen or area of another group that a
  transition leads to. A screen that includes shared areas names them.

  The **transitions** come from the offers: an element that `offers` an
  interaction is placed on its **host**, the nearest screen or shared area
  above it, and its host goes to each `leads_to` target of the
  interaction. The label is the element's label (or its local name) and,
  unless it is `unspecified`, the outcome. An interaction without a
  `leads_to` link has no transition: its next state is not known, and
  nothing is guessed. Equal transitions are drawn once.

  Everything is sorted by stable keys; the result does not depend on the
  order of elements and links.
  """

  alias SdmapSdk.{Element, Link}

  @top_level "(top level)"

  @typedoc "A diagnostic as the specification records it."
  @type diagnostic :: map()

  @typedoc """
  A node of the structure of a screen or area, in source order: an area
  (with `children`) or a UI element. `offers` are the addresses of the
  interactions it offers, `requests` those of the operations it requests
  without offering an interaction. `hints` say, by address of an offered
  interaction, how the element starts it: the attributes `event`,
  `target` and `swap` of the `offers` link, if it has any.
  """
  @type structure_node :: %{
          type: String.t(),
          kind: String.t() | nil,
          name: String.t(),
          label: String.t() | nil,
          conditional: boolean(),
          repeated: boolean(),
          offers: [String.t()],
          requests: [String.t()],
          hints: %{String.t() => %{String.t() => String.t()}},
          presents: [presented()],
          children: [structure_node()]
        }

  @typedoc """
  What a screen, area or UI element `presents` of a class or data type
  (its name): the fields it shows, edits and shows the errors of, and
  whether it shows the errors of the object as a whole (`"all"` or
  `"global"`).
  """
  @type presented :: %{
          class: String.t(),
          shows: [String.t()],
          edits: [String.t()],
          errors: [String.t()],
          object_errors: String.t() | nil,
          heuristic: boolean()
        }

  @typedoc """
  What an interaction `carries`: the class or data type (its name), the
  name the interface knows it by, and the fields it takes and gives
  (`nil` if none, `[]` for the object as a whole).
  """
  @type carried :: %{
          class: String.t(),
          name: String.t() | nil,
          input: [String.t()] | nil,
          output: [String.t()] | nil,
          heuristic: boolean()
        }

  @typedoc "A screen or shared area of a group, with its structure and diagnostics."
  @type member :: %{
          id: String.t(),
          type: String.t(),
          key: String.t(),
          name: String.t(),
          kind: String.t() | nil,
          includes: [String.t()],
          presents: [presented()],
          structure: [structure_node()],
          diagnostics: [diagnostic()]
        }

  @typedoc """
  A request of an interaction: the operation's technology, namespace and
  address, and the code that serves it (`heuristic` if only through a
  `matches` link).
  """
  @type request :: %{
          technology: String.t() | nil,
          namespace: String.t() | nil,
          address: String.t(),
          served_by: [%{name: String.t(), heuristic: boolean()}]
        }

  @typedoc """
  An outcome of an interaction, its feedback as the specification records
  it, and the screens or areas it leads to.
  """
  @type outcome :: %{
          name: String.t(),
          heuristic: boolean(),
          feedback: [map()],
          leads_to: [%{name: String.t(), heuristic: boolean()}]
        }

  @typedoc "An interaction offered in a group."
  @type interaction :: %{
          id: String.t(),
          address: String.t(),
          offered_at: [String.t()],
          requests: [request()],
          carries: [carried()],
          outcomes: [outcome()]
        }

  @typedoc "A state of the flow; `group` is set for a state of another group."
  @type state :: %{
          id: String.t(),
          type: String.t(),
          name: String.t(),
          includes: [String.t()],
          diagnostics: non_neg_integer(),
          group: String.t() | nil
        }

  @typedoc "A transition of the flow, between the ids of two states."
  @type transition :: %{from: String.t(), to: String.t(), label: String.t()}

  @typedoc "A group of an artifact's interface."
  @type group :: %{
          artifact: String.t(),
          artifact_name: String.t(),
          name: String.t(),
          members: [member()],
          states: [state()],
          transitions: [transition()],
          interactions: [interaction()]
        }

  @doc """
  The groups of the map's user interfaces, sorted by artifact name, artifact
  id, then group name. A map without screens and areas has none.
  """
  @spec groups([Element.t()], [Link.t()]) :: [group()]
  def groups(elements, links) do
    ctx = context(elements, links)

    members =
      for %Element{type: t} = e <- elements,
          t in ["screen", "area"],
          member?(e, ctx),
          do: e

    members
    |> Enum.group_by(&{&1.parent, folder(&1.key)})
    |> Enum.map(fn {{artifact, folder}, members} -> group(artifact, folder, members, ctx) end)
    |> Enum.sort_by(&{&1.artifact_name, &1.artifact, &1.name})
  end

  @doc """
  The flow of a group as a Mermaid `stateDiagram-v2`. States are `s0`,
  `s1`, … in the order of the group's states; every name is written with
  `SdmapUml.Mermaid.escape/1`.
  """
  @spec mermaid(group()) :: String.t()
  def mermaid(group) do
    ids = group.states |> Enum.with_index() |> Map.new(fn {s, i} -> {s.id, "s#{i}"} end)

    states =
      for s <- group.states do
        ["  state \"", state_label(s), "\" as ", ids[s.id], "\n"]
      end

    transitions =
      for t <- group.transitions do
        ["  ", ids[t.from], " --> ", ids[t.to], " : ", SdmapUml.Mermaid.escape(t.label), "\n"]
      end

    IO.iodata_to_binary(["stateDiagram-v2\n", states, transitions])
  end

  defp state_label(state) do
    stereotype = if state.type == "screen", do: "«screen»", else: "«area»"

    lines =
      [stereotype, SdmapUml.Mermaid.escape(state.name)] ++
        Enum.map(state.includes, &("+ " <> SdmapUml.Mermaid.escape(&1))) ++
        if(state.diagnostics > 0, do: ["#9888; #{state.diagnostics}"], else: []) ++
        if(state.group, do: [SdmapUml.Mermaid.escape("in " <> state.group)], else: [])

    Enum.intersperse(lines, "<br/>")
  end

  # Indexes over the map that every group needs.
  defp context(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})
    children = elements |> Enum.filter(& &1.parent) |> Enum.group_by(& &1.parent)
    by_type = Enum.group_by(links, & &1.type)
    from = fn type -> Enum.group_by(Map.get(by_type, type, []), & &1.from) end
    to = fn type -> Enum.group_by(Map.get(by_type, type, []), & &1.to) end

    %{
      by_id: by_id,
      children: children,
      offers: from.("offers"),
      offered_by: to.("offers"),
      requests: from.("requests"),
      includes: from.("includes"),
      leads_to: from.("leads_to"),
      presents: from.("presents"),
      carries: from.("carries"),
      exposed_by: to.("exposes"),
      matches: by_type |> Map.get("matches", []) |> matches()
    }
  end

  # Both directions of each matches link between operations.
  defp matches(links) do
    links
    |> Enum.flat_map(&[{&1.from, &1.to}, {&1.to, &1.from}])
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp ui_type?(%Element{type: t}), do: t in ["screen", "area"]
  defp ui_type?(_), do: false

  # A screen, or an area that is not inside a screen or area (shared).
  defp member?(%Element{type: "screen"}, _ctx), do: true
  defp member?(%Element{type: "area", parent: p}, ctx), do: not ui_type?(ctx.by_id[p])
  defp member?(_, _ctx), do: false

  defp folder(key) do
    path = key |> String.split(" > ", parts: 2) |> hd()

    case Path.dirname(path) do
      "." -> @top_level
      dir -> dir
    end
  end

  defp group(artifact, folder, members, ctx) do
    member_ids = MapSet.new(members, & &1.id)

    included =
      members
      |> Enum.flat_map(&Map.get(ctx.includes, &1.id, []))
      |> Enum.map(&ctx.by_id[&1.to])
      |> Enum.filter(&((&1 && member?(&1, ctx)) and not MapSet.member?(member_ids, &1.id)))
      |> Enum.uniq_by(& &1.id)

    hosts = members ++ included
    host_ids = MapSet.new(hosts, & &1.id)

    transitions =
      hosts
      |> Enum.flat_map(&offers_below(&1, ctx))
      |> Enum.flat_map(&transitions(&1, ctx))
      |> Enum.uniq()

    foreign =
      transitions
      |> Enum.map(& &1.to)
      |> Enum.uniq()
      |> Enum.reject(&MapSet.member?(host_ids, &1))
      |> Enum.map(&ctx.by_id[&1])

    states =
      Enum.map(sort_elements(members), &state(&1, nil, ctx)) ++
        Enum.map(sort_elements(included), &state(&1, other_group(&1, folder), ctx)) ++
        Enum.map(sort_elements(foreign), &state(&1, other_group(&1, folder), ctx))

    order = states |> Enum.with_index() |> Map.new(fn {s, i} -> {s.id, i} end)
    transitions = Enum.sort_by(transitions, &{order[&1.from], order[&1.to], &1.label})
    artifact_element = ctx.by_id[artifact]

    %{
      artifact: artifact || "",
      artifact_name: (artifact_element && artifact_element.name) || "",
      name: folder,
      members: members |> sort_elements() |> Enum.map(&member(&1, ctx)),
      states: states,
      transitions: transitions,
      interactions: interactions(members, ctx)
    }
  end

  defp other_group(element, folder) do
    case folder(element.key) do
      ^folder -> nil
      other -> other
    end
  end

  defp sort_elements(elements), do: Enum.sort_by(elements, &{&1.key, &1.id})

  defp state(element, other_group, ctx) do
    %{
      id: element.id,
      type: element.type,
      name: element.name,
      includes: includes(element, ctx),
      diagnostics: length(diagnostics(element, ctx)),
      group: other_group
    }
  end

  defp includes(element, ctx) do
    ctx.includes
    |> Map.get(element.id, [])
    |> Enum.map(&ctx.by_id[&1.to])
    |> Enum.reject(&is_nil/1)
    |> Enum.map(& &1.name)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp member(element, ctx) do
    %{
      id: element.id,
      type: element.type,
      key: element.key,
      name: element.name,
      kind: get_in(element.attributes, ["ui", "kind"]),
      includes: includes(element, ctx),
      presents: presents(element, ctx),
      structure: structure(element, ctx),
      diagnostics: diagnostics(element, ctx)
    }
  end

  # The UI children of an element, in source order, without shared areas.
  defp ui_children(element, ctx) do
    ctx.children
    |> Map.get(element.id, [])
    |> Enum.filter(&(&1.type in ["area", "ui_element"]))
    |> Enum.sort_by(&{get_in(&1.attributes, ["ui", "source_order"]) || 0, &1.key, &1.id})
  end

  defp structure(element, ctx) do
    for child <- ui_children(element, ctx) do
      ui = Map.get(child.attributes, "ui", %{})
      offers = Enum.map(offered(child, ctx), &address/1)
      requests = Enum.map(requested(child, ctx), &address/1)

      %{
        type: child.type,
        kind: ui["kind"],
        name: local_name(child, element),
        label: shown_label(ui),
        conditional: ui["conditional"] == true,
        repeated: ui["repeated"] == true,
        offers: offers,
        requests: if(offers == [], do: requests, else: []),
        hints: hints(child, ctx),
        presents: presents(child, ctx),
        children: if(child.type == "area", do: structure(child, ctx), else: [])
      }
    end
  end

  # The label to show: the text, or else its message key, which is
  # better than nothing where a bundle lacks the text.
  defp shown_label(ui), do: ui["label"] || ui["label_key"]

  # Where an interaction is offered: the element's kind and label, such
  # as `link “Find owners”`, or its local name when it has no label or
  # the name already ends with it.
  defp offered_name(element, parent) do
    local = local_name(element, parent)
    ui = Map.get(element.attributes, "ui", %{})

    case {ui["kind"], shown_label(ui)} do
      {kind, label} when is_binary(kind) and is_binary(label) ->
        if String.ends_with?(String.downcase(local), " " <> String.downcase(label)),
          do: local,
          else: kind <> " “" <> label <> "”"

      _ ->
        local
    end
  end

  defp local_name(element, parent) do
    prefix = parent.key <> " > "

    if String.starts_with?(element.key, prefix),
      do: String.replace_prefix(element.key, prefix, ""),
      else: element.name
  end

  defp offered(element, ctx) do
    ctx.offers
    |> Map.get(element.id, [])
    |> Enum.map(&ctx.by_id[&1.to])
    |> Enum.reject(&is_nil/1)
    |> Enum.sort_by(&{address(&1), &1.id})
  end

  # The hints of the element's offers links, by the offered address.
  defp hints(element, ctx) do
    for l <- Map.get(ctx.offers, element.id, []),
        interaction = ctx.by_id[l.to],
        interaction != nil,
        hints = Map.take(l.attributes, ["event", "target", "swap"]),
        hints != %{},
        into: %{},
        do: {address(interaction), hints}
  end

  defp requested(element, ctx) do
    ctx.requests
    |> Map.get(element.id, [])
    |> Enum.map(&ctx.by_id[&1.to])
    |> Enum.reject(&is_nil/1)
    |> Enum.sort_by(&{address(&1), &1.id})
  end

  defp address(element) do
    case get_in(element.attributes, ["contract"]) do
      %{"address" => address} -> address
      _ -> element.name
    end
  end

  # Diagnostics of a screen or area and of the areas inside it that are not
  # shared, sorted as the specification sorts them, each once.
  defp diagnostics(element, ctx) do
    own = Map.get(element.attributes, "diagnostics", [])

    inner =
      ctx.children
      |> Map.get(element.id, [])
      |> Enum.filter(&(&1.type == "area"))
      |> Enum.flat_map(&diagnostics(&1, ctx))

    (own ++ inner)
    |> Enum.uniq()
    |> Enum.sort_by(
      &{&1["path"] || "", &1["line"] || 0, &1["column"] || 0, &1["code"], &1["analyzer"],
       &1["detail"] || ""}
    )
  end

  # The elements below a host that offer something, with the host.
  defp offers_below(host, ctx) do
    for element <- descendants(host, ctx), offer <- Map.get(ctx.offers, element.id, []) do
      {host, element, offer.to}
    end
  end

  defp descendants(element, ctx) do
    ctx.children
    |> Map.get(element.id, [])
    |> Enum.filter(&(&1.type in ["area", "ui_element"]))
    |> Enum.flat_map(&[&1 | descendants(&1, ctx)])
  end

  defp transitions({host, element, interaction}, ctx) do
    label =
      shown_label(Map.get(element.attributes, "ui", %{})) ||
        local_name(element, ctx.by_id[element.parent] || host)

    for link <- Map.get(ctx.leads_to, interaction, []),
        target = ctx.by_id[link.to],
        target != nil,
        outcome <- Map.get(link.attributes, "outcomes", []) do
      suffix = if outcome == "unspecified", do: "", else: " · " <> outcome
      %{from: host.id, to: target.id, label: label <> suffix}
    end
  end

  # The interactions offered below the members of a group.
  defp interactions(members, ctx) do
    members
    |> Enum.flat_map(&offers_below(&1, ctx))
    |> Enum.group_by(fn {_host, _element, interaction} -> interaction end)
    |> Enum.flat_map(fn {id, offers} ->
      case ctx.by_id[id] do
        nil -> []
        interaction -> [interaction(interaction, offers, ctx)]
      end
    end)
    |> Enum.sort_by(&{&1.address, &1.id})
  end

  defp interaction(interaction, offers, ctx) do
    offered_at =
      offers
      |> Enum.map(fn {host, element, _} ->
        host.name <> " › " <> offered_name(element, ctx.by_id[element.parent] || host)
      end)
      |> Enum.uniq()
      |> Enum.sort()

    requests =
      offers
      |> Enum.flat_map(fn {_, element, _} -> requested(element, ctx) end)
      |> Enum.uniq_by(& &1.id)
      |> Enum.map(&request(&1, ctx))
      |> Enum.sort_by(&{&1.technology || "", &1.namespace || "", &1.address})

    %{
      id: interaction.id,
      address: address(interaction),
      offered_at: offered_at,
      requests: requests,
      carries: carries(interaction, ctx),
      outcomes: outcomes(interaction, ctx)
    }
  end

  defp presents(element, ctx) do
    for link <- Map.get(ctx.presents, element.id, []),
        target = ctx.by_id[link.to],
        target != nil do
      %{
        class: target.name,
        shows: Map.get(link.attributes, "shows", []),
        edits: Map.get(link.attributes, "edits", []),
        errors: Map.get(link.attributes, "errors", []),
        object_errors: link.attributes["object_errors"],
        heuristic: link.attributes["heuristic"] == true
      }
    end
    |> Enum.sort()
  end

  defp carries(interaction, ctx) do
    for link <- Map.get(ctx.carries, interaction.id, []),
        target = ctx.by_id[link.to],
        target != nil do
      %{
        class: target.name,
        name: link.attributes["name"],
        input: link.attributes["input"],
        output: link.attributes["output"],
        heuristic: link.attributes["heuristic"] == true
      }
    end
    |> Enum.sort()
  end

  defp request(operation, ctx) do
    contract = Map.get(operation.attributes, "contract", %{})

    exact = for link <- Map.get(ctx.exposed_by, operation.id, []), do: {link.from, false}

    matched =
      for other <- Map.get(ctx.matches, operation.id, []),
          link <- Map.get(ctx.exposed_by, other, []),
          do: {link.from, true}

    # Code that serves the operation itself wins over code found by pattern.
    served_by =
      if(exact == [], do: matched, else: exact)
      |> Enum.flat_map(fn {id, heuristic} ->
        case ctx.by_id[id] do
          nil -> []
          code -> [%{name: code_name(code, ctx), heuristic: heuristic}]
        end
      end)
      |> Enum.sort_by(&{&1.heuristic, &1.name})
      |> Enum.uniq_by(& &1.name)

    %{
      technology: contract["technology"],
      namespace: contract["namespace"],
      address: address(operation),
      served_by: served_by
    }
  end

  # A method with the name of its class, such as `OwnerController.show(long)`.
  defp code_name(%Element{type: "function", parent: parent} = method, ctx) do
    case ctx.by_id[parent] do
      nil -> method.name
      class -> class.name |> String.split(".") |> List.last() |> Kernel.<>("." <> method.name)
    end
  end

  defp code_name(element, _ctx), do: element.name

  defp outcomes(interaction, ctx) do
    links = Map.get(ctx.leads_to, interaction.id, [])

    for outcome <- Map.get(interaction.attributes, "outcomes", []) do
      name = outcome["name"]

      leads_to =
        for link <- links,
            name in Map.get(link.attributes, "outcomes", []),
            target = ctx.by_id[link.to],
            target != nil do
          %{name: target.name, heuristic: link.attributes["heuristic"] == true}
        end

      %{
        name: name,
        heuristic: outcome["heuristic"] == true,
        feedback: Map.get(outcome, "feedback", []),
        leads_to: leads_to |> Enum.uniq() |> Enum.sort_by(&{&1.name, &1.heuristic})
      }
    end
    |> Enum.sort_by(& &1.name)
  end
end
