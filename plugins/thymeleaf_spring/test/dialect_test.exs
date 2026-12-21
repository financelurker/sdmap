# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapThymeleafSpring.DialectTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.Dialect.{Address, Carries, Context, Document, Mark, Presents}
  alias SdmapSdk.{Element, Link}
  alias SdmapThymeleafSpring.Dialect

  doctest SdmapThymeleafSpring.Config
  doctest SdmapThymeleafSpring.Expressions

  # The templates, messages and configuration of the pet clinic that the
  # jar fixture packs.
  @resources Path.expand(
               "../../jar/test/fixtures/petclinic-thymeleaf-app/app/resources",
               __DIR__
             )
  @golden Path.expand("golden/petclinic.txt", __DIR__)
  @root "BOOT-INF/classes/"
  @p "io.sdmap.petclinic.owner."

  ## The map as the jar and spring analyzers leave it

  defp el(type, key, opts), do: Element.new(type, "app", key, opts)

  defp field(name, type, generic \\ nil),
    do: %{"name" => name, "type" => type, "generic_type" => generic}

  defp classes do
    [
      el("unit", @p <> "Person",
        name: "Person",
        attributes: %{
          "fields" => [
            field("firstName", "java.lang.String"),
            field("lastName", "java.lang.String")
          ]
        }
      ),
      el("unit", @p <> "Owner",
        name: "Owner",
        attributes: %{
          "super" => @p <> "Person",
          "fields" => [
            field("id", "java.lang.Integer"),
            field("telephone", "java.lang.String"),
            field("pets", "java.util.List", "java.util.List<#{@p}Pet>")
          ]
        }
      ),
      el("unit", @p <> "Pet",
        name: "Pet",
        attributes: %{"fields" => [field("name", "java.lang.String")]}
      )
    ]
  end

  defp owner_model,
    do: %{"name" => "owner", "type" => @p <> "Owner", "source" => "model_attribute"}

  defp view(target, opts \\ []),
    do: Map.merge(%{"kind" => "view", "target" => target}, Map.new(opts))

  defp handler(name, path, views, model \\ [owner_model()]) do
    method =
      el("function", @p <> "OwnerController##{name}()V",
        name: name,
        attributes: %{"spring" => %{"views" => views, "model" => model}}
      )

    [verb, url] = String.split(path, " ", parts: 2)
    address = SdmapSpec.Contract.http_address(verb, url)

    op =
      el("operation", SdmapSpec.Contract.key("http", "petclinic", address),
        name: address,
        attributes: %{
          "contract" => SdmapSpec.Contract.attribute("call", "http", "petclinic", address)
        }
      )

    {[method, op], [Link.new("exposes", method.id, op.id)]}
  end

  defp context(extra \\ []) do
    library =
      el("library", "org.thymeleaf:thymeleaf-spring6",
        attributes: %{"group" => "org.thymeleaf", "artifact" => "thymeleaf-spring6"}
      )

    handlers = [
      handler("initFindForm", "GET /owners/find", [view("owners/findOwners")]),
      handler("processFindForm", "GET /owners", [
        view("owners/findOwners", outcome: "error"),
        view("owners/ownersList", outcome: "ok")
      ]),
      handler("showOwner", "GET /owners/{ownerId}", [view("owners/ownerDetails")]),
      handler("initUpdateOwnerForm", "GET /owners/{ownerId}/edit", [
        view("owners/createOrUpdateOwnerForm")
      ]),
      handler(
        "processUpdateOwnerForm",
        "POST /owners/{ownerId}/edit",
        [
          view("owners/createOrUpdateOwnerForm", outcome: "error"),
          %{"kind" => "redirect", "target" => "/owners/{ownerId}", "outcome" => "ok"}
        ],
        [owner_model(), %{"name" => "message", "type" => "java.lang.String", "flash" => true}]
      )
    ]

    elements = [library | classes()] ++ Enum.flat_map(handlers, &elem(&1, 0)) ++ extra
    Context.new(elements, Enum.flat_map(handlers, &elem(&1, 1)))
  end

  ## Documents

  defp files do
    for path <- Path.wildcard(Path.join(@resources, "**/*")),
        File.regular?(path),
        into: %{},
        do: {@root <> Path.relative_to(path, @resources), File.read!(path)}
  end

  defp document(key, files) do
    path = @root <> key
    {:ok, tree} = SdmapHtml.parse(Map.fetch!(files, path))

    %Document{
      language: "html",
      source: "app",
      item: "artifact",
      path: path,
      key: key,
      tree: tree,
      read: fn name -> if b = files[name], do: {:ok, b}, else: {:error, :not_found} end
    }
  end

  defp templates do
    for {@root <> key, _} <- files(), String.ends_with?(key, ".html"), do: key
  end

  defp run(key, context \\ context(), files \\ files()) do
    {results, []} = SdmapSdk.Dialect.run([{Dialect, %{}}], document(key, files), context)

    case results do
      [{"thymeleaf_spring", result}] -> result
      [] -> nil
    end
  end

  defp tree_node(key, fun, files) do
    document(key, files).tree |> SdmapHtml.Tree.nodes() |> Enum.find(fun) |> Map.fetch!(:id)
  end

  defp with_attribute(key, name, value, files \\ files()),
    do:
      tree_node(
        key,
        &(is_struct(&1, SdmapHtml.Element) and SdmapHtml.Tree.attribute(&1, name) == value),
        files
      )

  defp class_id(name), do: Element.new("unit", "app", @p <> name).id

  ## Tests

  test "the pet clinic matches the golden file" do
    actual =
      Enum.map_join(Enum.sort(templates()), fn key ->
        "# #{key}\n" <> inspect(run(key), pretty: true, limit: :infinity) <> "\n"
      end)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "applies only with thymeleaf-spring in the map and takes no options" do
    refute Dialect.applies?(Context.new([], []))
    assert Dialect.applies?(context())
    assert Dialect.prefixes() == []
    assert Dialect.validate_options(%{}) == :ok

    assert Dialect.validate_options(%{"messages" => ["m"]}) ==
             {:error, [{"/messages", "is not an option of the thymeleaf_spring dialect"}]}
  end

  describe "the current URL" do
    test "a form without action sends to its page, with its method" do
      key = "templates/owners/createOrUpdateOwnerForm.html"
      form = with_attribute(key, "id", "add-owner-form")
      r = run(key)

      assert [
               %Address{
                 node: ^form,
                 technology: "http",
                 namespace: "petclinic",
                 address: "POST /owners/{}/edit",
                 mode: :replaces,
                 heuristic: true
               }
             ] = Enum.filter(r.addresses, &(&1.node == form))
    end

    test "a relative link is resolved against each URL of its page" do
      key = "templates/owners/ownerDetails.html"
      r = run(key)
      assert Enum.map(r.addresses, & &1.address) == ["GET /owners/{}/pets/new"]
    end

    test "a page whose handlers are unknown resolves nothing" do
      key = "templates/owners/ownersList.html"
      assert run(key).addresses == []
    end
  end

  describe "information" do
    test "th:object and th:field: the form carries the class and its fields edit it" do
      key = "templates/owners/createOrUpdateOwnerForm.html"
      r = run(key)
      form = with_attribute(key, "id", "add-owner-form")
      owner = class_id("Owner")

      assert [
               %Carries{
                 node: ^form,
                 target: ^owner,
                 input: ["firstName", "lastName", "telephone"],
                 name: "owner",
                 heuristic: true
               }
             ] = r.carries

      last = with_attribute(key, "id", "lastName")

      assert %Presents{edits: ["lastName"], target: ^owner, heuristic: true} =
               Enum.find(r.presents, &(&1.node == last and &1.edits != []))

      errors = for p <- r.presents, p.errors != [], uniq: true, do: p.errors
      assert errors == [["lastName"]]
    end

    test "th:text shows fields of the object, inherited ones and those of iterated items" do
      key = "templates/owners/ownerDetails.html"
      r = run(key)
      owner = class_id("Owner")
      shows = for p <- r.presents, p.target == owner, f <- p.shows, do: f
      assert Enum.sort(shows) == ["firstName", "lastName", "pets.name", "telephone"]
      assert r.carries == []
    end

    test "messages of the object as a whole present its object errors; a check does not" do
      key = "templates/owners/createOrUpdateOwnerForm.html"

      markup = """
      <p id="all" th:errors="*{*}">Errors</p>
      <ul id="any" th:if="${#fields.hasAnyErrors()}">
        <li id="global" th:each="e : ${#fields.globalErrors()}" th:text="${e}">Error</li>
      </ul>
      <p id="each" th:each="e : ${#fields.allErrors()}" th:text="${e}">Error</p>
      </form>
      """

      files = Map.update!(files(), @root <> key, &String.replace(&1, "</form>", markup))
      r = run(key, context(), files)
      owner = class_id("Owner")
      kinds = for p <- r.presents, p.object_errors, into: %{}, do: {p.node, p.object_errors}

      assert kinds == %{
               with_attribute(key, "id", "all", files) => "all",
               with_attribute(key, "id", "global", files) => "global",
               with_attribute(key, "id", "each", files) => "all"
             }

      assert Enum.all?(r.presents, &(&1.object_errors == nil or &1.target == owner))
    end

    test "a field that the class does not have is not recorded" do
      files =
        Map.update!(
          files(),
          @root <> "templates/owners/ownerDetails.html",
          &String.replace(&1, "*{telephone}", "*{phone}")
        )

      r = run("templates/owners/ownerDetails.html", context(), files)
      shows = for p <- r.presents, f <- p.shows, do: f
      refute "phone" in shows
      refute "telephone" in shows
    end

    test "a flash attribute is no model attribute of the view" do
      context =
        context()
        |> then(fn c ->
          Context.new(
            Enum.map(c.elements, fn
              %{type: "function", name: "showOwner"} = m ->
                put_in(m.attributes["spring"]["model"], [Map.put(owner_model(), "flash", true)])

              e ->
                e
            end),
            c.links
          )
        end)

      r = run("templates/owners/ownerDetails.html", context)
      assert r.presents == []
    end
  end

  test "labels come from the bundle that spring.messages.basename names" do
    key = "templates/owners/createOrUpdateOwnerForm.html"
    r = run(key)
    first = with_attribute(key, "id", "firstName")
    assert %Mark{label: label, label_key: "firstName"} = Enum.find(r.marks, &(&1.node == first))
    assert is_binary(label)

    files = Map.delete(files(), @root <> "application.properties")
    assert run(key, context(), files).marks == []
  end

  property "the result does not depend on the order of the map" do
    key = "templates/owners/createOrUpdateOwnerForm.html"
    c = context()
    expected = run(key, c)

    check all(
            es <- StreamData.constant(c.elements) |> StreamData.map(&Enum.shuffle/1),
            ls <- StreamData.constant(c.links) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 20
          ) do
      assert run(key, Context.new(es, ls)) == expected
    end
  end
end
