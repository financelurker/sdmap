# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliSplitTest do
  @moduledoc """
  An application says the same, however its classes are spread over its JARs: each
  application of the fixtures is read as it is and with every second class in a JAR
  that it bundles, and the links of both maps are compared.
  """

  use ExUnit.Case, async: false

  @moduletag :tmp_dir
  @moduletag timeout: 300_000

  @fixtures Path.expand("../../plugins/jar/test/fixtures", __DIR__)

  # What stands for the JARs themselves.
  @of_jars ~w(contains depends_on exports)

  # What analyzers find that still go through an application JAR by JAR.
  @by_jar ~w(carries copies exposes implements maps matches reads_resource references represents requires)

  # And what is different in the other links, by application and cause: `-` is missing
  # in the split application and `+` is only there. An entry leaves with its cause.
  @known [
    # The aspect is at the classes: each JAR has a part of the package.
    {"aop-app",
     [
       "+intercepts LoggingAspect#time -> OrderService",
       "+intercepts LoggingAspect#time -> PaymentService",
       "-intercepts LoggingAspect#time -> io.sdmap.aop.service"
     ]},
    # The effect is at the caller: the JAR of the caller does not know that the
    # repository inherits the method.
    {"callbacks-app",
     [
       "+writes OrderKeeper#inArchive -> sql io.sdmap:callbacks-app order_lines possible",
       "+writes OrderKeeper#inArchive -> sql io.sdmap:callbacks-app orders",
       "+writes OrderService#cancel -> sql io.sdmap:callbacks-app order_lines possible",
       "+writes OrderService#cancel -> sql io.sdmap:callbacks-app orders"
     ]},
    {"shop-app",
     [
       "+reads OrderService#known -> sql io.sdmap:shop-app shop.orders",
       "+writes CatalogService#remove -> sql io.sdmap:shop-app tag",
       "+writes OrderService#place -> sql io.sdmap:shop-app shop.orders",
       "+writes TagImport#saveAll -> sql io.sdmap:shop-app tag possible"
     ]},
    # The gRPC analyzers look for services, interceptors and constant addresses in one JAR.
    {"checkout-client",
     [
       "+requests AuditClient#price -> grpc - shop.v1.Pricing/GetQuote",
       "-requests AuditClient#price -> grpc shop shop.v1.Pricing/GetQuote"
     ]},
    {"devh-client",
     [
       "-requests NamedClient#greet -> grpc greeter io.sdmap.greeter.v1.Greeter/SayHello"
     ]},
    {"grpc-app",
     [
       "-intercepts AuditInterceptor#interceptCall -> grpc GreeterService",
       "-intercepts LoggingInterceptor#interceptCall -> grpc GreeterService",
       "-intercepts TracingInterceptor#interceptCall -> grpc_java channel dns:///Orders.Shop.svc:8443",
       "-requests OrderClient#find -> grpc orders.shop.svc shop.orders.v1.OrderService/GetOrder",
       "-requests OrderClient#place -> grpc orders.shop.svc shop.orders.v1.OrderService/PlaceOrder"
     ]},
    {"grpc-spring-app",
     [
       "-intercepts grpc_spring interceptor AuditInterceptor -> grpc GreeterService",
       "-intercepts grpc_spring interceptor LoggingInterceptor -> grpc CollectorService",
       "-intercepts grpc_spring interceptor RetryInterceptor -> grpc_spring channel pricing",
       "-requests OrderGateway#place -> grpc orders.shop.svc shop.orders.v1.OrderService/PlaceOrder"
     ]},
    {"lognet-app",
     [
       "-intercepts lognet_grpc interceptor AuthInterceptor -> grpc GreeterService",
       "-intercepts lognet_grpc interceptor AuthInterceptor -> grpc InternalGreeter",
       "-intercepts lognet_grpc interceptor MetricsInterceptor -> grpc GreeterService"
     ]},
    {"plain-client",
     [
       "-requests TargetClient#greet -> grpc greeter io.sdmap.greeter.v1.Greeter/SayHello"
     ]},
    {"spring-client",
     [
       "-requests DirectClient#greet -> grpc greeter io.sdmap.greeter.v1.Greeter/SayHello",
       "-requests ImportedClient#greet -> grpc greeter io.sdmap.greeter.v1.Greeter/SayHello"
     ]},
    {"spring-grpc-app",
     [
       "-intercepts spring interceptor AuditInterceptor -> grpc GreeterEndpoint",
       "-intercepts spring interceptor AuthInterceptor -> grpc GreeterEndpoint",
       "-requests OrderGateway#place -> grpc orders.shop.svc shop.orders.v1.OrderService/PlaceOrder"
     ]},
    # The JPA analyzer looks for listeners in the JAR of the entity.
    {"callbacks-app",
     [
       "-intercepts AuditTrail#stamp -> Order",
       "-intercepts AuditTrail#stamp -> OrderLog",
       "-intercepts OrderListener#check -> Order",
       "-intercepts OrderListener#created -> Order",
       "-intercepts OrderListener#mixed -> Order",
       "-intercepts OrderListener#removing -> Order",
       "-intercepts Stamped#touch -> Order",
       "-intercepts aspect spring_data audit -> Order"
     ]},
    # The JPA analyzer looks for the entity of a join table in one JAR.
    {"shop-app",
     [
       "-reads CatalogDao#relatedTags -> sql io.sdmap:shop-app product_tag",
       "-reads CatalogDao#tagged -> sql io.sdmap:shop-app product_tag",
       "-reads ProductRepository#findByTags_NameOrderByNameAsc -> sql io.sdmap:shop-app product_tag",
       "-writes CatalogAdmin#change -> sql io.sdmap:shop-app product_tag possible",
       "-writes CatalogFacade#add -> sql io.sdmap:shop-app product_tag possible",
       "-writes ProductCatalogService#rename -> sql io.sdmap:shop-app product_tag possible",
       "-writes TagImport#either -> sql io.sdmap:shop-app product_tag possible"
     ]},
    # The analyzer of files follows a path in one JAR.
    {"file-app",
     [
       "+writes CatalogExport#export -> file - {}/catalog.json",
       "-writes CatalogExport#export -> file - /out/catalog/catalog.json"
     ]},
    # The `jar` analyzer links calls across JARs with less knowledge than within one.
    {"callbacks-app",
     [
       "+calls Statements#anonymous -> Statements$1#run"
     ]},
    {"events-app",
     [
       "+calls Checkout#refund -> Checkout#lambda$refund$0 possible",
       "-calls Checkout#refund -> Checkout#lambda$refund$0",
       "-calls OrderService#make -> OrderShipped#<init>"
     ]},
    {"handed-app",
     [
       "-calls Plans#<clinit> -> Plans#lambda$static$0"
     ]}
  ]

  test "an application says the same as one JAR and as two", %{tmp_dir: dir} do
    differences =
      Path.join(@fixtures, "**/*.jar")
      |> Path.wildcard()
      |> Task.async_stream(&{Path.basename(&1, ".jar"), differences(&1, dir)}, timeout: :infinity)
      |> Enum.flat_map(fn {:ok, {name, found}} -> for d <- found, do: {name, d} end)

    known = for {name, all} <- @known, d <- all, do: {name, d}

    assert differences -- known == []
    # What no longer differs leaves the list.
    assert known -- differences == []
  end

  defp differences(jar, dir) do
    dir = Path.join(dir, Path.basename(jar, ".jar"))
    whole = links(Path.join(dir, "whole"), %{"app" => File.read!(jar)})
    split = links(Path.join(dir, "split"), split(jar))

    Enum.map(whole -- split, &("-" <> text(&1))) ++ Enum.map(split -- whole, &("+" <> text(&1)))
  end

  # The link with the names of classes without packages and those of methods without types.
  defp text({type, from, to, runs}),
    do: String.trim_trailing("#{type} #{short(from)} -> #{short(to)} #{runs}")

  defp short(key) do
    key
    |> String.replace(~r/\(.*/, "")
    |> String.replace(~r/(?<![\w.])(?:[a-z]\w*\.)+(?=[A-Z][\w$]*(?:#|$))/, "")
  end

  # Where the layouts of an application have their classes and their libraries.
  @layouts [
    {"BOOT-INF/classes/", "BOOT-INF/lib/"},
    {"WEB-INF/classes/", "WEB-INF/lib/"},
    {"", "lib/"}
  ]

  # Every second class, with those inside it, is in a JAR that the application has
  # where its layout has its libraries.
  defp split(jar) do
    {:ok, files} = jar |> String.to_charlist() |> :zip.unzip([:memory])
    files = for {name, content} <- files, do: {to_string(name), content}
    names = for {name, _} <- files, do: name

    {classes, libraries} =
      Enum.find(@layouts, fn {classes, _} ->
        Enum.any?(names, &String.starts_with?(&1, classes))
      end)

    outer = &(&1 |> String.split("$") |> hd() |> String.replace_suffix(".class", ""))
    class? = &(String.starts_with?(&1, classes) and String.ends_with?(&1, ".class"))
    all = for name <- names, class?.(name), uniq: true, do: outer.(name)
    moved = all |> Enum.sort() |> Enum.drop(1) |> Enum.take_every(2) |> MapSet.new()

    {core, app} =
      Enum.split_with(files, fn {name, _} -> class?.(name) and outer.(name) in moved end)

    core =
      zip(for {name, content} <- core, do: {String.replace_prefix(name, classes, ""), content})

    %{"app" => zip(app ++ [{libraries <> "core.jar", core}]), "core" => core}
  end

  defp zip(files) do
    files = for {name, content} <- files, do: {String.to_charlist(name), content}
    {:ok, {_, bytes}} = :zip.create(~c"a.jar", files, [:memory])
    bytes
  end

  # The links of the map of the JARs, by the keys of their ends.
  defp links(dir, jars) do
    File.mkdir_p!(dir)
    for {id, bytes} <- jars, do: File.write!(Path.join(dir, id <> ".jar"), bytes)

    sources =
      for {id, _} <- jars,
          do: %{
            "id" => id,
            "type" => "jar",
            "mode" => "refreshed",
            "options" => %{"path" => id <> ".jar"}
          }

    config = Path.join(dir, "sdmap.json")

    File.write!(
      config,
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => "Split",
        "snapshot" => "snapshot",
        "sources" => sources,
        "outputs" => [%{"type" => "json", "path" => "out"}]
      })
    )

    {:ok, _} = SdmapCore.acquire(config, SdmapCli.plugins())
    {:ok, _config, map} = SdmapCore.build_map(config, SdmapCli.plugins(), cache: false)

    # A method that a class only inherits is one of the class if the other JAR has it.
    ends =
      for e <- map.elements,
          not is_map_key(e.attributes, "inherited"),
          into: %{},
          do: {e.id, name(e)}

    for l <- map.links,
        l.type not in @of_jars and l.type not in @by_jar,
        is_map_key(ends, l.from) and is_map_key(ends, l.to),
        uniq: true,
        do: {l.type, ends[l.from], ends[l.to], l.attributes["runs"]}
  end

  # The key without the source that some hold.
  defp name(%{type: type, key: key}) when type in ["function", "unit"], do: key

  defp name(e),
    do: e.key |> String.split(" ") |> Enum.map_join(" ", &if(&1 == "core", do: "app", else: &1))
end
