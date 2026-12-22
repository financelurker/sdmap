# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.RuleBeans do
  @moduledoc """
  The bean methods that the rules of Spring's method security call, such as
  `mayRead` in `@PreAuthorize("@guard.mayRead(#id)")`: they run with each
  call of the method the rule guards, though no code there calls them.

  A bean is found by its name: that of a class with a stereotype, of a
  Spring Data repository, of a `@Bean` method (its class is the return
  type) or in Spring XML. Its method is found by name and number of
  arguments, in the class or the nearest super type that has one. A call
  that fits no bean or method, or several, is reported and not guessed.
  """

  alias SdmapSdk.Element
  alias SdmapSpel.{Node, Tree}
  alias SdmapSpring.{Beans, Data, Java, Registrations}

  # The rules, with their phase and the order of their interceptors in
  # Spring Security (`AuthorizationInterceptorsOrder`).
  @rules %{
    "pre_filter" => {"before", 100},
    "pre_authorize" => {"before", 200},
    "post_authorize" => {"after_returning", 500},
    "post_filter" => {"after_returning", 600}
  }

  @typedoc "The classes of the beans, by bean name."
  @type beans :: %{String.t() => [Element.t()]}

  @typedoc "A called method, and when it runs."
  @type call :: %{method: Element.t(), phase: String.t(), order: integer()}

  @doc "The classes of the artifact's beans by bean name."
  @spec beans(Java.t(), [Element.t()]) :: beans()
  def beans(java, classes) do
    named =
      for class <- classes,
          Beans.component?(java, class) or Data.repository?(java, class),
          do: {Beans.bean_name(java, class), class.key}

    produced =
      for class <- classes,
          method <- Java.methods(java, class),
          Beans.bean_method?(java, method),
          do: {Registrations.bean_name(method), method.attributes["returns"]}

    (named ++ produced ++ Map.to_list(java.xml_ids))
    |> Enum.uniq()
    |> Enum.group_by(&elem(&1, 0), &java.types[elem(&1, 1)])
  end

  @doc """
  The order of the interceptor of the outermost of the rules in `settings`
  (those of the concern `security`), or nil without such a rule.
  """
  @spec order(map()) :: integer() | nil
  def order(settings) do
    for({key, {_phase, order}} <- @rules, Map.has_key?(settings, key), do: order)
    |> Enum.min(fn -> nil end)
  end

  @doc """
  The methods that the rules in `settings` call, sorted by ID, each once
  (`around` if it runs before and after), and the calls that were not
  found, as text (`@guard.mayRead`). A method's order is the one after its
  rule's interceptor, so that it runs inside.
  """
  @spec calls(Java.t(), beans(), map()) :: {[call()], [String.t()]}
  def calls(java, beans, settings) do
    found =
      for {key, {phase, order}} <- @rules,
          is_binary(settings[key]),
          {:ok, node} <- [SdmapSpel.parse(settings[key])],
          {bean, name, arity} <- bean_calls(node) do
        case methods(java, beans[bean], name, arity) do
          [method] -> %{method: method, phase: phase, order: order + 1}
          _ -> "@#{bean}.#{name}"
        end
      end

    {missing, calls} = Enum.split_with(found, &is_binary/1)

    calls =
      for {_id, same} <- calls |> Enum.group_by(& &1.method.id) |> Enum.sort() do
        first = Enum.min_by(same, & &1.order)

        if Enum.all?(same, &(&1.phase == first.phase)),
          do: first,
          else: %{first | phase: "around"}
      end

    {calls, missing |> Enum.uniq() |> Enum.sort()}
  end

  defp bean_calls(node) do
    Tree.walk(node, [], fn
      %Node{
        kind: :compound,
        children: [
          %Node{kind: :bean, value: {"@", bean}},
          %Node{kind: :method, value: name, children: arguments} | _
        ]
      },
      acc ->
        [{bean, name, length(arguments)} | acc]

      _node, acc ->
        acc
    end)
  end

  defp methods(java, [%Element{} = class], name, arity) do
    java
    |> Java.hierarchy(class)
    |> Enum.find_value([], fn type ->
      fitting =
        Enum.filter(Java.methods(java, type), fn m ->
          Java.method_name(m) == name and length(m.attributes["parameters"] || []) == arity
        end)

      if fitting != [], do: fitting
    end)
  end

  defp methods(_java, _none_or_several, _name, _arity), do: []
end
