# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Quiet do
  @moduledoc """
  Which calls surely throw nothing: the nodes of a control flow that run only code of the
  classes which has no `throw` and calls nothing that may throw. They get `throws: false`.

      try {
          Order order = draft(id);      // only creates an object: throws: false
          orders.save(order);           // a library: may throw
      } catch (Exception e) { … }

  What Java throws by itself, without a `throw` (a `NullPointerException`, no memory, a class
  whose static initializer fails), does not count, as any code may do that, and nor does a
  `toString` that it calls to join texts. Of the
  JDK, only the methods in this module throw nothing. Any other call of a library may throw, and
  so may one of a method without code, of a method whose flow is cut, and of one of a class that
  could not be read or whose calls the code does not show (Groovy). A `throw` or call in a range
  with a handler for every `Throwable` stays within the method.

  It is about the code that the call names: what the framework puts around it, such as the
  commit of a transaction or an aspect, may throw all the same.

  The work grows with the calls: each method is looked at once, and then once for each call of
  a method that may throw.
  """

  alias SdmapJavaArchive.{ClassFile, Hierarchy}

  # What calls no code of the application and states no exception, but for a missing object.
  @jdk ~r"""
  ^java\.(
    lang\.(
      Object\#(<init>|getClass)\(
      |(Record|Enum)\#<init>\(
      |Enum\#(name|ordinal)\(
      |String\#(length|isEmpty|isBlank|trim|strip|toLowerCase|toUpperCase|hashCode|equals
        |equalsIgnoreCase|startsWith|endsWith|contains|concat|toString)\(
      |StringBuilder\#(<init>\((Ljava/lang/String;)?\)|append\(([ZCIJFD]|Ljava/lang/String;)\)|toString\(|length\()
      |(Boolean|Byte|Character|Short|Integer|Long|Float|Double)\#(valueOf\([ZBCSIJFD]\)|\w+Value\()
      |System\#(currentTimeMillis|nanoTime|lineSeparator)\(
    )
    |util\.(
      (ArrayList|LinkedList|HashMap|LinkedHashMap|HashSet|LinkedHashSet|TreeMap|TreeSet|ArrayDeque
        |concurrent\.ConcurrentHashMap)\#<init>\(\)
      |Objects\#isNull\(|Objects\#nonNull\(
      |Optional\#(empty|isPresent|isEmpty|ofNullable)\(
      |UUID\#randomUUID\(
    )
    |time\.(Instant|LocalDate|LocalDateTime|LocalTime|OffsetDateTime|ZonedDateTime)\#now\(\)
  )
  """x

  @doc """
  The classes with `throws: false` at each such node. `resolved` has what each reference
  resolves to, as `SdmapJavaArchive.Hierarchy.resolve/2` gives it, `overriding` what
  `SdmapJavaArchive.Hierarchy.overrides/1` gives. Without `alone?`, classes
  of other sources may override the methods of these.
  """
  @spec mark(
          [ClassFile.t()],
          %{Hierarchy.ref() => term()},
          Hierarchy.t(),
          [Hierarchy.overriding()],
          boolean()
        ) :: [ClassFile.t()]
  def mark(classes, resolved, hierarchy, overriding, alone? \\ true) do
    targets = targets(resolved, hierarchy, alone?)
    loud = loud(classes, targets, overriding)
    quiet? = fn key -> Enum.all?(runs(key, targets), &(&1 not in loud and &1 != :other)) end

    for class <- classes do
      %{class | methods: Enum.map(class.methods, &marked(&1, quiet?))}
    end
  end

  defp marked(%{control_flow: %{"nodes" => nodes} = flow} = method, quiet?) do
    nodes =
      for node <- nodes do
        if calls?(node) and quiet?.(node["method"]),
          do: Map.put(node, "throws", false),
          else: node
      end

    %{method | control_flow: %{flow | "nodes" => nodes}}
  end

  defp marked(method, _quiet?), do: method

  # The methods that may throw: those that do it themselves, and all that call them.
  defp loud(classes, targets, overrides) do
    read =
      for class <- classes, m <- class.methods do
        called = if hidden?(class, m), do: :throws, else: called(m.control_flow, targets)
        {key({class.name, m.name, m.descriptor}), called}
      end

    # What overrides a method may run where that is called.
    overriding = for {over, base, _via, _kind} <- overrides, do: {key(over), key(base)}

    callers =
      for({caller, called} <- read, is_list(called), one <- called, do: {one, caller})
      |> Enum.concat(overriding)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    first = for {key, :throws} <- read, do: key
    spread(first, MapSet.new(first), callers)
  end

  defp spread([], loud, _callers), do: loud

  defp spread([key | rest], loud, callers) do
    new = for caller <- Map.get(callers, key, []), caller not in loud, uniq: true, do: caller
    spread(new ++ rest, Enum.into(new, loud), callers)
  end

  # Whether a method calls others that its flow does not have: those of the components of a
  # record, where Java makes the method, and any in Groovy.
  defp hidden?(%{kind: "record"}, %{name: name, control_flow: %{"nodes" => nodes}})
       when name in ["equals", "hashCode", "toString"],
       do: not Enum.any?(nodes, &calls?/1)

  defp hidden?(class, _method), do: "groovy.lang.GroovyObject" in class.interfaces

  # What a method runs outside of a range that catches everything, or that it throws.
  defp called(%{"nodes" => nodes, "truncated" => false} = flow, targets) do
    caught =
      for %{"exception" => type, "nodes" => inside} <- flow["regions"],
          type in ["any", "java.lang.Throwable"],
          i <- inside,
          into: MapSet.new(),
          do: i

    open =
      if MapSet.size(caught) == 0,
        do: nodes,
        else: for({node, i} <- Enum.with_index(nodes), i not in caught, do: node)

    if Enum.any?(open, &throws?/1), do: :throws, else: all_called(open, targets)
  end

  defp called(_flow, _targets), do: :throws

  # One that may throw and is not in the classes settles it.
  defp all_called(nodes, targets) do
    keys = for node <- nodes, calls?(node), uniq: true, do: node["method"]

    Enum.reduce_while(keys, [], fn key, called ->
      case runs(key, targets) do
        [:other] -> {:halt, :throws}
        more -> {:cont, more ++ called}
      end
    end)
  end

  defp throws?(%{"kind" => "throw"}), do: true
  # A call of which the class file does not tell the method, or an object without its constructor.
  defp throws?(%{"kind" => kind} = node) when kind in ["call", "create"],
    do: not is_map_key(node, "method") and node["lambda"] != true

  defp throws?(_node), do: false

  # A lambda or a method reference runs elsewhere.
  defp calls?(%{"lambda" => true}), do: false

  defp calls?(%{"kind" => kind, "method" => key}) when is_binary(key),
    do: kind in ["call", "create"]

  defp calls?(_node), do: false

  # The method that a call names, `:other` for one that may throw and is not in the classes.
  defp runs(key, targets) do
    case targets[key] do
      nil -> if key =~ @jdk, do: [], else: [:other]
      target -> [target]
    end
  end

  # The method that each reference names, unless a class that is not known may override it.
  defp targets(resolved, hierarchy, alone?) do
    for {{type, _, _} = ref, {:ok, target}} <- resolved,
        (alone? and not Hierarchy.more_below?(hierarchy, type)) or
          not Hierarchy.overridable?(hierarchy, target),
        into: %{},
        do: {key(ref), key(target)}
  end

  defp key({class, name, descriptor}), do: "#{class}##{name}#{descriptor}"
end
