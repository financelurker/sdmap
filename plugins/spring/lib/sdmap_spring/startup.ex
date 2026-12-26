# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Startup do
  @moduledoc """
  The start of the application as a `trigger` (technology `startup`), and
  a `handles` link to it from each method of a bean that Spring calls
  while the application starts:

    * a method with `@PostConstruct` (`jakarta.annotation`,
      `javax.annotation`);
    * `afterPropertiesSet()` of an `InitializingBean`;
    * the method that `initMethod` of a `@Bean` method names, in the class
      that the method returns;
    * `run` of a `CommandLineRunner` or an `ApplicationRunner`;
    * `afterSingletonsInstantiated()` of a `SmartInitializingSingleton`;
    * a `@Bean` method that returns one of these four interfaces, since it
      builds the object that Spring calls, mostly as a lambda: the method
      `calls` the code of that lambda.

  The bean is a class of the artifact (`SdmapSpring.Proxied.classes/1`); the
  method is the one that runs for it, its own or the nearest of a super
  class that the map holds.

  There is one trigger per application, an element of that application:
  of the artifact, or of each application that bundles the artifact as a
  module (`SdmapSql.homes/2`), since the beans of a module start with the
  application. An artifact without such a method has no trigger.
  """

  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.Contract
  alias SdmapSpring.{Events, Java, Proxied}

  @bean "org.springframework.context.annotation.Bean"
  @post_construct ~w(jakarta.annotation.PostConstruct javax.annotation.PostConstruct)

  # The methods of Spring's interfaces that it calls on a bean at the start.
  @callbacks %{
    "org.springframework.beans.factory.InitializingBean" => "afterPropertiesSet()V",
    "org.springframework.beans.factory.SmartInitializingSingleton" =>
      "afterSingletonsInstantiated()V",
    "org.springframework.boot.ApplicationRunner" =>
      "run(Lorg/springframework/boot/ApplicationArguments;)V",
    "org.springframework.boot.CommandLineRunner" => "run([Ljava/lang/String;)V"
  }

  @doc """
  The triggers and `handles` links of the artifact's `classes`, with
  `homes` the applications that the artifact belongs to
  (`SdmapSql.homes/2`), each with its namespace.
  """
  @spec analyze(Java.t(), [Element.t()], Proxied.t(), [{Element.t(), String.t()}]) ::
          %{elements: [Element.t()], links: [Link.t()]}
  def analyze(java, classes, proxied, homes) do
    methods =
      (Enum.flat_map(Proxied.classes(proxied), &called(java, &1)) ++
         Enum.flat_map(classes, &made(java, &1)))
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(& &1.key)

    triggers = if methods == [], do: [], else: Enum.map(homes, &trigger/1)

    %{
      elements: triggers,
      links: for(t <- triggers, m <- methods, do: Link.new("handles", m.id, t.id))
    }
  end

  defp trigger({home, namespace}) do
    Element.new("trigger", home.source, Contract.key("startup", namespace, "start"),
      name: "start of #{home.name}",
      parent: home.id,
      layers: ["jobs", "spring"],
      attributes: %{"contract" => Contract.attribute("trigger", "startup", namespace, "start")}
    )
  end

  # The methods that Spring calls on a bean of `class`.
  defp called(java, class) do
    declared = declared(java, class)

    callbacks =
      for type <- Events.super_types(java, class.key), s = @callbacks[type], s != nil, do: s

    annotated =
      for m <- declared,
          Enum.any?(@post_construct, &Java.has?(java, Java.annotations(m), &1)),
          do: Java.signature(m)

    for s <- Enum.uniq(callbacks ++ annotated),
        m = Enum.find(declared, &(Java.signature(&1) == s)),
        m != nil,
        do: m
  end

  # Of the `@Bean` methods of `class`: those that build an object which
  # Spring calls, and the init methods of the beans that they return.
  defp made(java, class) do
    for m <- Java.methods(java, class),
        a <- Java.find(java, Java.annotations(m), @bean),
        returns = m.attributes["returns"],
        handler <-
          if(is_map_key(@callbacks, returns), do: [m], else: init_method(java, a, returns)),
        do: handler
  end

  defp init_method(java, bean, returns) do
    with name when name != nil <- Java.string(bean, "initMethod"),
         %{} = class <- java.types[returns],
         %{} = init <- Enum.find(declared(java, class), &(Java.signature(&1) == name <> "()V")) do
      [init]
    else
      _ -> []
    end
  end

  # The methods of a class and its super classes, nearest first.
  defp declared(java, class),
    do: for(c <- Java.super_classes(java, class), m <- Java.methods(java, c), do: m)
end
