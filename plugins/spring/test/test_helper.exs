# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapSpring.TestHelper do
  @moduledoc false

  # The sample app of the JAR plugin's tests, and what the jar analyzer
  # finds in it (its golden file). Plugins do not depend on each other, so
  # the jar analyzer's result is read from that file instead of computed.
  @fixture Path.expand("../../jar/test/fixtures/sample-app/sample-app.jar", __DIR__)
  @jar_golden Path.expand("../../jar/test/golden/sample-app.jsonl", __DIR__)

  @shop Path.expand("../../jar/test/fixtures/shop-app/shop-app.jar", __DIR__)
  @shop_golden Path.expand("../../jar/test/golden/shop-app.jsonl", __DIR__)

  def fixture, do: File.read!(@fixture)

  @doc "The shop app: HTTP clients and configuration with profiles and fake secrets."
  def shop, do: File.read!(@shop)

  @doc "What the jar analyzer finds in the shop app."
  def shop_elements, do: golden_elements(@shop_golden)

  @events Path.expand("../../jar/test/fixtures/events-app/events-app.jar", __DIR__)
  @events_golden Path.expand("../../jar/test/golden/events-app.jsonl", __DIR__)

  @doc "The events app: Spring application events, published and listened to."
  def events, do: File.read!(@events)

  @doc "What the jar analyzer finds in the events app."
  def events_elements, do: golden_elements(@events_golden)

  @doc "The links the jar analyzer finds in the events app, such as `calls`."
  def events_links, do: golden_links(@events_golden)

  @files Path.expand("../../jar/test/fixtures/file-app/file-app.jar", __DIR__)
  @files_golden Path.expand("../../jar/test/golden/file-app.jsonl", __DIR__)

  @doc """
  The file app: files and classpath resources read and written through
  the JDK and Spring's `Resource`, with the jar analyzer's elements and
  `calls` links.
  """
  def file_app(elements \\ golden_elements(@files_golden)),
    do: %{input(File.read!(@files), elements) | links: golden_links(@files_golden)}

  @doc "What the jar analyzer finds in the file app."
  def file_app_elements, do: golden_elements(@files_golden)

  @pipelines Path.expand("../../jar/test/fixtures/pipeline-app/pipeline-app.jar", __DIR__)
  @pipelines_golden Path.expand("../../jar/test/golden/pipeline-app.jsonl", __DIR__)

  @doc "The pipeline app: Java streams, Reactor Mono and Flux, and callbacks."
  def pipeline_app,
    do: %{
      input(File.read!(@pipelines), golden_elements(@pipelines_golden))
      | links: golden_links(@pipelines_golden)
    }

  @messaging Path.expand("../../jar/test/fixtures/messaging-app/messaging-app.jar", __DIR__)
  @messaging_golden Path.expand("../../jar/test/golden/messaging-app.jsonl", __DIR__)

  @doc """
  The messaging app: Kafka templates and listener container factories
  with interceptors, a Rabbit listener container factory with a post
  processor, and the code that sends and listens, with the jar analyzer's
  elements and `calls` links.
  """
  def messaging_app,
    do: %{
      input(File.read!(@messaging), golden_elements(@messaging_golden))
      | links: golden_links(@messaging_golden)
    }

  @neo4j Path.expand("../../jar/test/fixtures/neo4j-app/neo4j-app.jar", __DIR__)
  @neo4j_golden Path.expand("../../jar/test/golden/neo4j-app.jsonl", __DIR__)

  @doc """
  The Neo4j app: entities, a repository, `Neo4jTemplate` and `Neo4jClient`
  of Spring Data Neo4j, with the jar analyzer's elements and `calls` links.
  """
  def neo4j_app(elements \\ golden_elements(@neo4j_golden)),
    do: %{input(File.read!(@neo4j), elements) | links: golden_links(@neo4j_golden)}

  @doc "What the jar analyzer finds in the Neo4j app."
  def neo4j_app_elements, do: golden_elements(@neo4j_golden)

  @jdbc Path.expand("../../jar/test/fixtures/jdbc-app/jdbc-app.jar", __DIR__)
  @jdbc_golden Path.expand("../../jar/test/golden/jdbc-app.jsonl", __DIR__)

  @doc """
  The Spring Data JDBC app: aggregates, repositories and
  `JdbcAggregateTemplate`, with the jar analyzer's elements and `calls`
  links.
  """
  def jdbc_app(elements \\ jdbc_app_elements()),
    do: %{input(File.read!(@jdbc), elements) | links: golden_links(@jdbc_golden)}

  @doc "What the jar analyzer finds in the Spring Data JDBC app."
  def jdbc_app_elements, do: golden_elements(@jdbc_golden)

  @http_clients Path.expand(
                  "../../jar/test/fixtures/http-clients-app/http-clients-app.jar",
                  __DIR__
                )
  @http_clients_golden Path.expand("../../jar/test/golden/http-clients-app.jsonl", __DIR__)

  @doc """
  The HTTP clients app: `RestTemplate`, `RestClient` and `WebClient` beans
  with interceptors and filters, and the services that call them, with the
  jar analyzer's elements and `calls` links.
  """
  def http_clients_app,
    do: %{
      input(File.read!(@http_clients), golden_elements(@http_clients_golden))
      | links: golden_links(@http_clients_golden)
    }

  @aspects_app Path.expand("../../jar/test/fixtures/aspects-app/aspects-app.jar", __DIR__)
  @aspects_golden Path.expand("../../jar/test/golden/aspects-app.jsonl", __DIR__)

  @doc """
  The aspects app: declarative transactions on beans, an interface, a
  composed annotation, the Jakarta annotation and a Spring Data
  repository, with the jar analyzer's elements and `calls` links.
  """
  def aspects_app(elements \\ golden_elements(@aspects_golden)),
    do: %{input(File.read!(@aspects_app), elements) | links: golden_links(@aspects_golden)}

  @doc "What the jar analyzer finds in the aspects app."
  def aspects_app_elements, do: golden_elements(@aspects_golden)

  @injection_app Path.expand("../../jar/test/fixtures/injection-app/injection-app.jar", __DIR__)
  @injection_golden Path.expand("../../jar/test/golden/injection-app.jsonl", __DIR__)

  @doc """
  The injection app: beans of classes, `@Bean` methods and a FactoryBean,
  and a bean that gets them injected in each way, with the jar analyzer's
  elements and `calls` links.
  """
  def injection_app(elements \\ golden_elements(@injection_golden)),
    do: %{input(File.read!(@injection_app), elements) | links: golden_links(@injection_golden)}

  @doc "What the jar analyzer finds in the injection app."
  def injection_app_elements, do: golden_elements(@injection_golden)

  @modules Path.expand("../../jar/test/fixtures/modules", __DIR__)
  @modules_golden Path.expand("../../jar/test/golden/modules.jsonl", __DIR__)

  @doc """
  Two modules of one application as the jar sources `core` and `web`,
  with the jar analyzer's elements and links.
  """
  def modules do
    jars =
      for id <- ["core", "web"], into: %{}, do: {id, File.read!("#{@modules}/modules-#{id}.jar")}

    input = input(<<>>, golden_elements(@modules_golden))

    %{
      input
      | sources: for({id, _bytes} <- jars, do: %{hd(input.sources) | id: id}),
        read: fn id, "artifact" -> {:ok, jars[id]} end,
        links: golden_links(@modules_golden)
    }
  end

  @web_aspects_app Path.expand(
                     "../../jar/test/fixtures/web-aspects-app/web-aspects-app.jar",
                     __DIR__
                   )
  @web_aspects_golden Path.expand("../../jar/test/golden/web-aspects-app.jsonl", __DIR__)

  @doc """
  The web aspects app: servlet filters, handler interceptors, controller
  advice and a WebFlux filter round two controllers, with the jar
  analyzer's elements and `calls` links.
  """
  def web_aspects_app(elements \\ golden_elements(@web_aspects_golden)),
    do: %{
      input(File.read!(@web_aspects_app), elements)
      | links: golden_links(@web_aspects_golden)
    }

  @doc "What the jar analyzer finds in the web aspects app."
  def web_aspects_app_elements, do: golden_elements(@web_aspects_golden)

  @mvc_app Path.expand("../../jar/test/fixtures/mvc-app/mvc-app.jar", __DIR__)
  @mvc_golden Path.expand("../../jar/test/golden/mvc-app.jsonl", __DIR__)

  @doc """
  The MVC app: view controllers like the Spring pet clinic's, with model
  attributes, validation, redirects and `ModelAndView`, with the jar
  analyzer's elements and `calls` links.
  """
  def mvc_app,
    do: %{
      input(File.read!(@mvc_app), golden_elements(@mvc_golden))
      | links: golden_links(@mvc_golden)
    }

  @security_app Path.expand("../../jar/test/fixtures/security-app/security-app.jar", __DIR__)
  @security_golden Path.expand("../../jar/test/golden/security-app.jsonl", __DIR__)
  @security5_app Path.expand("../../jar/test/fixtures/security5-app/security5-app.jar", __DIR__)
  @security5_golden Path.expand("../../jar/test/golden/security5-app.jsonl", __DIR__)

  @doc """
  The security app: two filter chains of Spring Security 6 in the lambda
  DSL and ignored paths, round four controllers, with the jar analyzer's
  elements and `calls` links.
  """
  def security_app(elements \\ security_app_elements()),
    do: %{input(File.read!(@security_app), elements) | links: golden_links(@security_golden)}

  @doc "What the jar analyzer finds in the security app."
  def security_app_elements, do: golden_elements(@security_golden)

  @doc """
  The Spring Security 5 app: URL rules in `configure(HttpSecurity)` of a
  `WebSecurityConfigurerAdapter`, round two controllers.
  """
  def security5_app(elements \\ security5_app_elements()),
    do: %{input(File.read!(@security5_app), elements) | links: golden_links(@security5_golden)}

  @doc "What the jar analyzer finds in the Spring Security 5 app."
  def security5_app_elements, do: golden_elements(@security5_golden)

  @aop_app Path.expand("../../jar/test/fixtures/aop-app/aop-app.jar", __DIR__)
  @aop_golden Path.expand("../../jar/test/golden/aop-app.jsonl", __DIR__)

  @doc """
  The Spring AOP app: two `@Aspect` beans with named, combined and
  unsupported pointcuts over services, a repository and a controller, an
  advisor bean without advice, and an XML `<aop:config>` that nothing loads.
  """
  def aop_app(elements \\ aop_app_elements()),
    do: %{input(File.read!(@aop_app), elements) | links: golden_links(@aop_golden)}

  @doc "What the jar analyzer finds in the Spring AOP app."
  def aop_app_elements, do: golden_elements(@aop_golden)

  @advisors_app Path.expand("../../jar/test/fixtures/advisors-app/advisors-app.jar", __DIR__)
  @advisors_golden Path.expand("../../jar/test/golden/advisors-app.jsonl", __DIR__)

  @doc """
  The app with an advisor bean for each kind of pointcut and of advice, one
  of them in XML, over two services.
  """
  def advisors_app(elements \\ advisors_app_elements()),
    do: %{input(File.read!(@advisors_app), elements) | links: golden_links(@advisors_golden)}

  @doc "What the jar analyzer finds in the app with advisors."
  def advisors_app_elements, do: golden_elements(@advisors_golden)

  @callbacks_app Path.expand("../../jar/test/fixtures/callbacks-app/callbacks-app.jar", __DIR__)
  @callbacks_golden Path.expand("../../jar/test/golden/callbacks-app.jsonl", __DIR__)
  @callbacks_jpa_golden Path.expand("../../jpa/test/golden/callbacks-app.jsonl", __DIR__)

  @doc """
  The callbacks app as the `jar` and `jpa` analyzers leave it: entities
  with callbacks and listeners, a repository and a service that stores,
  finds, removes and closes orders.
  """
  def callbacks_app do
    elements =
      enriched(
        golden_elements(@callbacks_golden) ++ golden_elements(@callbacks_jpa_golden),
        @callbacks_jpa_golden
      )

    links = golden_links(@callbacks_golden) ++ golden_links(@callbacks_jpa_golden)
    %{input(File.read!(@callbacks_app), elements) | links: links}
  end

  @contracts ~w(operation channel dataset trigger)

  @doc "How tests name an element: a contract by its name, any other element by its key."
  def label(%{type: type, name: name}) when type in @contracts, do: name
  def label(element), do: element.key

  def jar_elements, do: golden_elements(@jar_golden)

  @flyway_golden Path.expand("../../flyway/test/golden/shop-app.jsonl", __DIR__)
  @jpa_golden Path.expand("../../jpa/test/golden/shop-app.jsonl", __DIR__)

  @doc """
  The shop app as the `jar`, `flyway` and `jpa` analyzers leave it: their
  elements and links (from their golden files), as input for Spring Data
  and for the callers of a method (the jar analyzer's `calls` links).
  """
  def shop_with_tables do
    elements =
      enriched(
        shop_elements() ++ golden_elements(@flyway_golden) ++ golden_elements(@jpa_golden),
        @jpa_golden
      )

    links =
      golden_links(@shop_golden) ++ golden_links(@flyway_golden) ++ golden_links(@jpa_golden)

    %{input(shop(), elements) | links: links}
  end

  @grpc_app Path.expand("../../jar/test/fixtures/spring-grpc-app/spring-grpc-app.jar", __DIR__)
  @grpc_jar_golden Path.expand("../../jar/test/golden/spring-grpc-app.jsonl", __DIR__)
  @grpc_java_golden Path.expand("../../grpc_java/test/golden/spring-grpc-app.jsonl", __DIR__)

  @doc """
  The Spring gRPC app as the `jar` and `grpc_java` analyzers leave it: their
  elements and links, with the enrichments of `grpc_java` applied (from
  their golden files).
  """
  def grpc_app, do: grpc_input(@grpc_app, @grpc_jar_golden, @grpc_java_golden)

  @devh_app Path.expand("../../jar/test/fixtures/grpc-spring-app/grpc-spring-app.jar", __DIR__)
  @devh_jar_golden Path.expand("../../jar/test/golden/grpc-spring-app.jsonl", __DIR__)
  @devh_java_golden Path.expand("../../grpc_java/test/golden/grpc-spring-app.jsonl", __DIR__)

  @doc "The grpc-spring (`net.devh`) app, as `grpc_app/0` gives the Spring gRPC app."
  def devh_app, do: grpc_input(@devh_app, @devh_jar_golden, @devh_java_golden)

  @lognet_app Path.expand("../../jar/test/fixtures/lognet-app/lognet-app.jar", __DIR__)
  @lognet_jar_golden Path.expand("../../jar/test/golden/lognet-app.jsonl", __DIR__)
  @lognet_java_golden Path.expand("../../grpc_java/test/golden/lognet-app.jsonl", __DIR__)

  @doc "The LogNet app, as `grpc_app/0` gives the Spring gRPC app."
  def lognet_app, do: grpc_input(@lognet_app, @lognet_jar_golden, @lognet_java_golden)

  @checkout_app Path.expand("../../jar/test/fixtures/grpc-shop/checkout-client.jar", __DIR__)
  @checkout_jar_golden Path.expand("../../jar/test/golden/checkout-client.jsonl", __DIR__)
  @checkout_java_golden Path.expand("../../grpc_java/test/golden/checkout-client.jsonl", __DIR__)

  @doc "The shop's checkout client, with channel and stub beans, as `grpc_app/0` gives the Spring gRPC app."
  def checkout_app, do: grpc_input(@checkout_app, @checkout_jar_golden, @checkout_java_golden)

  defp grpc_input(app, jar_golden, grpc_java_golden) do
    elements =
      enriched(
        golden_elements(jar_golden) ++ golden_elements(grpc_java_golden),
        grpc_java_golden
      )

    %{input(File.read!(app), elements) | links: golden_links(grpc_java_golden)}
  end

  # The elements with the enrichments of a golden file applied.
  defp enriched(elements, golden) do
    lines = for line <- String.split(File.read!(golden), "\n", trim: true), do: JSON.decode!(line)
    enrichments = for %{"enrich" => id} = e <- lines, into: %{}, do: {id, e}

    for e <- elements do
      case enrichments[e.id] do
        nil ->
          e

        en ->
          %{
            e
            | layers: Enum.sort(Enum.uniq(e.layers ++ en["layers"])),
              attributes: Map.merge(e.attributes, en["attributes"])
          }
      end
    end
  end

  defp golden_links(path) do
    for line <- String.split(File.read!(path), "\n", trim: true),
        json = JSON.decode!(line),
        Map.has_key?(json, "from") do
      SdmapSdk.Link.new(json["type"], json["from"], json["to"], json["attributes"])
    end
  end

  defp golden_elements(path) do
    for line <- String.split(File.read!(path), "\n", trim: true),
        json = JSON.decode!(line),
        Map.has_key?(json, "key") do
      %SdmapSdk.Element{
        id: json["id"],
        type: json["type"],
        key: json["key"],
        name: json["name"],
        source: json["source"],
        parent: json["parent"],
        layers: json["layers"],
        attributes: json["attributes"]
      }
    end
  end

  @doc """
  `input` with a second jar source `boot`: a Spring Boot application with
  `properties` as its application.properties, which bundles `bundled`, the
  artifact of a module or libraries, as its libraries.
  """
  def in_application(input, bundled, properties \\ "") do
    boot =
      SdmapSdk.Element.new("artifact", "boot", "artifact",
        name: "boot",
        attributes: %{"layout" => "spring-boot"}
      )

    libraries =
      for e <- bundled do
        SdmapSdk.Element.new("library", "boot", e.attributes["purl"],
          name: e.name,
          parent: boot.id,
          attributes: Map.take(e.attributes, ~w(group artifact version))
        )
      end

    entries = [{~c"BOOT-INF/classes/application.properties", properties}]
    {:ok, {_name, jar}} = :zip.create(~c"boot.jar", entries, [:memory])
    app = hd(input.sources)

    %{
      input
      | sources: [app, %{app | id: "boot"}],
        elements: [boot | libraries] ++ input.elements,
        read: fn
          "boot", "artifact" -> {:ok, jar}
          source, item -> input.read.(source, item)
        end
    }
  end

  @doc "An analyzer input with the sample app as jar source `app`."
  def input(bytes \\ fixture(), elements \\ jar_elements(), options \\ %{}) do
    sha = SdmapSpec.Id.digest(bytes)

    source = %SdmapSdk.Analyzer.SnapshotSource{
      id: "app",
      type: "jar",
      mode: :pinned,
      items: [
        %{
          key: "artifact",
          sha256: sha,
          size: byte_size(bytes),
          origin: "build/sample-app.jar",
          revision: "sha256:" <> sha
        }
      ]
    }

    %SdmapSdk.Analyzer.Input{
      sources: [source],
      read: fn "app", "artifact" -> {:ok, bytes} end,
      elements: elements,
      links: [],
      options: options
    }
  end
end
