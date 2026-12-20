# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Registrations do
  @moduledoc """
  What a `@Bean` method registers on the client or factory it builds
  (interceptors, filters, post processors), read from the bytecode with
  `SdmapJavaArchive.Addresses`, and which client bean the receiver of a call
  names.

  A registration is a call such as `RestTemplateBuilder.interceptors` or
  `KafkaTemplate.setProducerInterceptor`, given as `{class, method}` with
  the name of the method that the registered code runs; or with that name
  and a property, for a call on the list a getter returns (`add` on
  `getInterceptors()` is `{"intercept", "interceptors"}`). Each argument,
  or each element of a varargs array, is one interceptor. Its class is
  that of the object the code creates (`new AuthInterceptor()`), or the
  declared type of the bean method's parameter or of the field it passes;
  a lambda (of one of the registration's interfaces) is matched to the
  method's lambdas in order, and its code is the `@Bean` method that
  writes it, since the lambda's own method is synthetic. An interceptor
  whose code cannot be read so is `unresolved`, not guessed.
  """

  alias SdmapSpring.Java

  @bean "org.springframework.context.annotation.Bean"
  @qualifier "org.springframework.beans.factory.annotation.Qualifier"

  @typedoc """
  An interceptor: `id`, which names its setup component (its class, or
  for a lambda the key of its body), its `name`, the key of the method
  whose code runs (`code`: a lambda's `@Bean` method; `nil` to look it up
  as the method `runs` of the class), what its component stands for
  (`represents`: a class or a `@Bean` method, by key), its `phase`, and
  whether it applies to every client of its kind (`global`).
  """
  @type interceptor :: %{
          id: String.t(),
          name: String.t(),
          runs: String.t(),
          code: String.t() | nil,
          represents: String.t() | nil,
          phase: String.t(),
          global: boolean()
        }

  @typedoc "An interceptor whose class the code does not show: where it is registered."
  @type unresolved :: %{method: SdmapSdk.Element.t(), line: pos_integer() | nil}

  @typedoc """
  Registrations: `{class, method}` of the call, and the method the
  registered code runs, or that and the property the call's receiver must be.
  """
  @type registrations :: %{
          {String.t(), String.t()} => String.t() | {String.t(), String.t()}
        }

  @doc """
  The interceptors that `method` of `class` registers, in the order of
  the code, each with `phase`, and those that could not be read.
  `parsed` is the class file parsed with the registrations as
  `addresses`; `interfaces` are the interfaces of what is registered,
  which are no classes of an interceptor and whose lambdas count.
  """
  @spec registered(
          SdmapSdk.Element.t(),
          map(),
          SdmapSdk.Element.t(),
          registrations(),
          [String.t()],
          String.t()
        ) :: {[interceptor()], [unresolved()]}
  def registered(method, parsed, class, registrations, interfaces, phase) do
    signature = Java.signature(method)

    code =
      Enum.find(parsed.methods, %{addresses: [], lambdas: []}, fn m ->
        "#{m.name}#{m.descriptor}" == signature
      end)

    lambdas = for {target, {iface, _, _}} <- code.lambdas, iface in interfaces, do: target
    context = %{method: method, class: class, interfaces: interfaces, phase: phase}

    {interceptors, unresolved, _lambdas} =
      code.addresses
      |> Enum.flat_map(fn site ->
        case {registrations[registration(site)], site.receiver} do
          {nil, _} -> []
          {{runs, p}, [{:property, {_, p, _}}]} -> Enum.map(arguments(site), &{site, runs, &1})
          {{_runs, _property}, _receiver} -> []
          {runs, _} -> Enum.map(arguments(site), &{site, runs, &1})
        end
      end)
      |> Enum.reduce({[], [], lambdas}, &register(&1, &2, context))

    {Enum.reverse(interceptors), Enum.reverse(unresolved)}
  end

  # One registered interceptor: its class, else the next lambda of the
  # method, else unresolved.
  defp register({site, runs, argument}, {found, missing, lambdas}, context) do
    %{method: method, phase: phase} = context

    case {interceptor_class(argument, context), lambdas} do
      {nil, [target | rest]} ->
        {[lambda_interceptor(target, method, runs, phase, false) | found], missing, rest}

      {nil, []} ->
        {found, [%{method: method, line: Java.call_line(method, site)} | missing], lambdas}

      {c, _} ->
        {[class_interceptor(c, runs, phase, false) | found], missing, lambdas}
    end
  end

  @doc "An interceptor of a class, whose method `runs` runs."
  @spec class_interceptor(String.t(), String.t(), String.t(), boolean()) :: interceptor()
  def class_interceptor(class, runs, phase, global) do
    %{
      id: class,
      name: class |> String.split(".") |> List.last(),
      runs: runs,
      code: nil,
      represents: class,
      phase: phase,
      global: global
    }
  end

  @doc """
  An interceptor written as a lambda (`{class, name, descriptor}` of its
  body) in `method`: its code is that method, since the lambda's own
  method is synthetic and views leave it out, and its component stands
  for it.
  """
  @spec lambda_interceptor(
          {String.t(), String.t(), String.t()},
          SdmapSdk.Element.t(),
          String.t(),
          String.t(),
          boolean()
        ) :: interceptor()
  def lambda_interceptor({class, name, descriptor}, method, runs, phase, global) do
    %{
      id: "#{class}##{name}#{descriptor}",
      name: Java.method_name(method) <> " lambda",
      runs: runs,
      code: method.key,
      represents: method.key,
      phase: phase,
      global: global
    }
  end

  defp registration(%{call: {class, name, _}}), do: {class, name}

  # Each interceptor a registration passes: the elements of an array (the
  # varargs of additionalInterceptors), else the argument itself, each as
  # its value and its detail.
  defp arguments(%{arguments: [value | _], details: [detail | _], elements: [elements | _]}) do
    case {detail, elements} do
      {{:array, values}, list} when is_list(list) -> Enum.zip(values, list)
      _ -> [{value, detail}]
    end
  end

  defp arguments(_site), do: []

  defp interceptor_class({_value, {:object, class}}, context), do: concrete(class, context)

  defp interceptor_class({[{:parameter, i}], _detail}, context),
    do: concrete(Enum.at(context.method.attributes["parameters"] || [], i), context)

  defp interceptor_class({[{:field, {_owner, _name, descriptor}}], _detail}, context),
    do: concrete(type_of(descriptor), context)

  defp interceptor_class(_argument, _context), do: nil

  # Neither an interface of what is registered nor a class of the Java
  # platform (such as the ArrayList a list of interceptors is built in).
  defp concrete(class, %{interfaces: interfaces}) do
    if class in interfaces or (is_binary(class) and String.starts_with?(class, "java.")),
      do: nil,
      else: class
  end

  defp type_of("L" <> rest), do: rest |> String.trim_trailing(";") |> String.replace("/", ".")
  defp type_of(_descriptor), do: nil

  @doc "The bean name of a `@Bean` method: the annotation's `name` or `value`, else the method's name."
  @spec bean_name(SdmapSdk.Element.t()) :: String.t()
  def bean_name(method) do
    case Enum.find(Java.annotations(method), &(&1["type"] == @bean)) do
      nil ->
        Java.method_name(method)

      bean ->
        Java.string(bean, "name") || Java.string(bean, "value") || Java.method_name(method)
    end
  end

  @doc """
  The bean names of the `clients` (maps with `bean` and `type`) that a
  call of a method of `class` is made on, by its receiver, sorted; `[]`
  if the receiver names none. For a field (also read through a local
  variable): the bean that its `@Qualifier` names, else the bean named
  like the field, else the only client whose type `assignable` (field
  type, client type) accepts. Any other receiver names no client.
  """
  @spec clients_of(
          Java.t(),
          [
            %{
              required(:bean) => String.t(),
              required(:type) => String.t(),
              optional(atom()) => term()
            }
          ],
          SdmapSdk.Element.t(),
          term(),
          (String.t(), String.t() -> boolean())
        ) :: [String.t()]
  def clients_of(java, clients, class, [{:field, {owner, name, _descriptor}}], assignable) do
    owner_class = java.types[owner] || class

    case java |> Java.fields(owner_class) |> Map.get(name) do
      nil -> []
      field -> injected(clients, field, assignable)
    end
  end

  def clients_of(_java, _clients, _class, _receiver, _assignable), do: []

  @doc """
  The bean names of the `clients` that Spring injects into a field or
  parameter (`name`, `type`, `annotations`): the bean that its
  `@Qualifier` names, else the bean named like it, else the only client
  whose type `assignable` (its type, client type) accepts; `[]` if none
  or several fit.
  """
  @spec injected(
          [
            %{
              required(:bean) => String.t(),
              required(:type) => String.t(),
              optional(atom()) => term()
            }
          ],
          map(),
          (String.t(), String.t() -> boolean())
        ) :: [String.t()]
  def injected(clients, field, assignable) do
    typed =
      Enum.filter(clients, &(field["type"] == &1.type or assignable.(field["type"], &1.type)))

    qualifier =
      Enum.find_value(field["annotations"] || [], fn a ->
        if a["type"] == @qualifier, do: Java.string(a, "value")
      end)

    named = fn name -> for c <- typed, c.bean == name, do: c.bean end

    cond do
      qualifier != nil -> named.(qualifier)
      named.(field["name"]) != [] -> named.(field["name"])
      length(typed) == 1 -> Enum.map(typed, & &1.bean)
      true -> []
    end
  end
end
