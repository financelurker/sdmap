# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.ViewsTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSdk.Element
  alias SdmapSpec.CanonicalJson
  alias SdmapSpring.{Analyzer, Java, Views}

  doctest SdmapSpring.Views

  @golden Path.expand("golden/mvc-app.jsonl", __DIR__)
  @owners "io.sdmap.mvc.owner.OwnerController#"
  @pets "io.sdmap.mvc.owner.PetController#"
  @visits "io.sdmap.mvc.owner.VisitController#"
  @welcome "io.sdmap.mvc.system.WelcomeController#"
  @owner "io.sdmap.mvc.owner.Owner"

  # The `spring` attribute of each method of the MVC app with model
  # attributes or views, by method key.
  defp facts do
    input = mvc_app()
    {:ok, c} = Analyzer.analyze(input)
    keys = Map.new(input.elements, &{&1.id, &1.key})

    for e <- c.enrichments,
        spring = e.attributes["spring"],
        is_map(spring) and (Map.has_key?(spring, "views") or Map.has_key?(spring, "model")),
        into: %{},
        do: {keys[e.element], spring}
  end

  defp views(facts, key),
    do: for(v <- facts[key]["views"], do: {v["kind"], v["target"], v["outcome"], v["condition"]})

  defp model(facts, key),
    do: for(m <- facts[key]["model"] || [], do: {m["name"], m["source"], m["type"]})

  test "matches the golden file for the MVC app, built twice" do
    actual =
      facts()
      |> Enum.sort()
      |> Enum.map_join(fn {key, spring} ->
        CanonicalJson.encode!(%{"method" => key, "spring" => spring}) <> "\n"
      end)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"

    assert facts() == facts()
  end

  test "a failed validation returns the form, a success redirects" do
    f = facts()

    assert views(f, @owners <> "processCreationForm(L#{path(@owner)};" <> binding_redirect()) == [
             {"view", "owners/createOrUpdateOwnerForm", "error", "hasErrors()"},
             {"redirect", "/owners/{}", "ok", nil}
           ]

    assert views(f, @owners <> "processUpdateOwnerForm(L#{path(@owner)};" <> update()) == [
             {"view", "owners/createOrUpdateOwnerForm", "error", "hasErrors()"},
             {"redirect", "/owners/{ownerId}/edit", "error", "rejectValue(…)"},
             {"redirect", "/owners/{ownerId}", "ok", nil}
           ]

    assert [view] = f[@owners <> "initFindForm()Ljava/lang/String;"]["views"]
    refute is_map_key(view, "heuristic")
  end

  test "a rejection before the check is decided by the check" do
    key =
      @pets <>
        "processCreationForm(L#{path(@owner)};Lio/sdmap/mvc/owner/Pet;" <>
        "Lorg/springframework/validation/BindingResult;Lorg/springframework/ui/ModelMap;)" <>
        "Ljava/lang/String;"

    assert views(facts(), key) == [
             {"view", "pets/createOrUpdatePetForm", "error", "hasErrors()"},
             {"redirect", "/owners/{ownerId}", "ok", nil}
           ]
  end

  test "a helper's view and model attributes count for the handler" do
    key =
      @owners <>
        "processFindForm(IL#{path(@owner)};Lorg/springframework/validation/BindingResult;" <>
        "Lorg/springframework/ui/Model;)Ljava/lang/String;"

    f = facts()

    assert views(f, key) == [
             {"view", "owners/findOwners", "error", "rejectValue(…)"},
             {"redirect", "/owners/{}", "ok", nil},
             {"view", "owners/ownersList", "ok", nil}
           ]

    assert model(f, key) == [
             {"currentPage", "code", "java.lang.Integer"},
             {"listOwners", "code", "java.util.List"},
             {"owner", "method", @owner},
             {"owner", "parameter", @owner}
           ]
  end

  test "a forward to a path that the application answers leads on to it" do
    input = mvc_app()
    {:ok, c} = Analyzer.analyze(input)
    keys = Map.new(input.elements ++ c.elements, &{&1.id, &1.key})

    assert [{@welcome <> "home()Ljava/lang/String;", "http - GET /", [line], "after_returning"}] =
             for(
               %{type: "requests"} = l <- c.links,
               do: {keys[l.from], keys[l.to], l.attributes["lines"], l.attributes["phase"]}
             )

    assert is_integer(line)
  end

  test "ModelAndView, RedirectView, forward and an exception handler" do
    f = facts()

    assert views(f, @owners <> "showOwner(I)Lorg/springframework/web/servlet/ModelAndView;") ==
             [{"view", "owners/ownerDetails", "ok", nil}]

    assert [%{"name" => "owner", "heuristic" => true, "type" => @owner, "source" => "code"} | _] =
             f[@owners <> "showOwner(I)Lorg/springframework/web/servlet/ModelAndView;"]["model"]

    # A branch on something else than an error check: neither path is
    # told apart as a success or an error.
    assert views(f, @welcome <> "about(Z)Lorg/springframework/web/servlet/ModelAndView;") == [
             {"view", "about/details", "unspecified", nil},
             {"view", "about/summary", "unspecified", nil}
           ]

    # A method that returns nothing renders the view of its constant path,
    # without the extension; a path with a variable names none.
    assert views(f, @welcome <> "legal()V") == [{"view", "about/legal", "ok", nil}]
    refute Map.has_key?(f[@welcome <> "page()V"], "views")

    assert views(f, @welcome <> "home()Ljava/lang/String;") == [{"forward", "/", "ok", nil}]

    assert views(f, @pets <> "delete(I)Lorg/springframework/web/servlet/view/RedirectView;") ==
             [{"redirect", "/owners/{ownerId}", "ok", nil}]

    visit =
      @visits <>
        "processNewVisitForm(L#{path(@owner)};ILio/sdmap/mvc/owner/Visit;" <>
        "Lorg/springframework/validation/BindingResult;)Ljava/lang/String;"

    assert {"view", "pets/createOrUpdateVisitForm", "error",
            "catch java.lang.IllegalStateException"} in views(
             f,
             visit
           )
  end

  test "model attributes from methods, parameters, maps and flash attributes" do
    f = facts()

    init_pet =
      @pets <>
        "initCreationForm(L#{path(@owner)};Lorg/springframework/ui/ModelMap;)Ljava/lang/String;"

    assert [
             %{"name" => "owner", "source" => "method", "method" => @pets <> "findOwner" <> _},
             %{"name" => "owner", "source" => "parameter"} = owner,
             %{"name" => "pet", "source" => "code", "line" => 44},
             %{
               "name" => "types",
               "source" => "method",
               "type" => "java.util.Collection",
               "generic_type" => "java.util.Collection<io.sdmap.mvc.owner.PetType>"
             }
           ] = f[init_pet]["model"]

    refute Map.has_key?(owner, "heuristic")

    visit = @visits <> "initNewVisitForm(ILjava/util/Map;)Ljava/lang/String;"
    assert model(f, visit) == [{"visit", "code", "io.sdmap.mvc.owner.Visit"}]

    new_visit =
      @visits <>
        "processNewVisitForm(L#{path(@owner)};ILio/sdmap/mvc/owner/Visit;" <>
        "Lorg/springframework/validation/BindingResult;)Ljava/lang/String;"

    assert [
             %{"name" => "owner", "source" => "parameter"},
             %{"name" => "visit", "source" => "parameter"}
           ] = f[new_visit]["model"]

    created = f[@owners <> "processCreationForm(L#{path(@owner)};" <> binding_redirect()]["model"]
    flash = for m <- created, m["flash"], do: m["name"]
    assert flash == ["error", "message"]
  end

  test "model attributes of a void method and of an advice that applies" do
    f = facts()
    site = "io.sdmap.mvc.system.SiteModel#"

    assert [
             %{"name" => "featured", "source" => "method", "method" => ^site <> "featured" <> _},
             %{"name" => "siteName", "source" => "method", "method" => ^site <> "site" <> _} =
               added
           ] = f[@welcome <> "welcome()Ljava/lang/String;"]["model"]

    refute Map.has_key?(added, "line")

    # The advice names this package only.
    refute Enum.any?(
             f[@owners <> "initFindForm()Ljava/lang/String;"]["model"],
             &(&1["name"] == "featured")
           )
  end

  describe "a parameter without @ModelAttribute" do
    @form "a.Form"

    test "is a model attribute whatever annotations do not bind it" do
      form = [{"form", @form, nil}]
      assert bound(@form) == form
      assert bound(@form, ["jakarta.validation.Valid"]) == form
      assert bound(@form, ["org.springframework.validation.annotation.Validated"]) == form
      assert bound(@form, ["org.springframework.lang.Nullable"]) == form
      assert bound(@form, ["a.Checked"]) == form
      assert bound(@form <> "[]") == [{"formList", @form <> "[]", nil}]
    end

    test "is none if an annotation binds it, also as a meta-annotation" do
      for a <- ~w(web.bind.annotation.RequestBody web.bind.annotation.SessionAttribute
                  security.core.annotation.AuthenticationPrincipal),
          do: assert(bound(@form, ["org.springframework." <> a]) == [])

      assert bound(@form, ["a.CurrentUser"]) == []
    end

    test "is none if its type is simple or Spring resolves it" do
      for type <- ~w(int int[] java.lang.String java.lang.String[] java.nio.file.Path
                     a.Status a.Status[] a.Amount a.Login a.Settings
                     org.springframework.data.domain.Pageable
                     org.springframework.web.multipart.MultipartFile[]),
          do: assert(bound(type) == [], type)

      file = "org.springframework.web.multipart.MultipartFile"
      assert bound("java.util.List", [], "java.util.List<#{file}>") == []
    end

    test "is heuristic if its type is not in the map or the artifact resolves arguments" do
      assert bound("b.Other") == [{"other", "b.Other", true}]

      resolver =
        unit("a.TenantResolver", %{
          "interfaces" => ["org.springframework.web.method.support.HandlerMethodArgumentResolver"]
        })

      assert bound(@form, [], nil, [resolver]) == [{"form", @form, true}]

      # Spring asks no other resolver where the annotation is given.
      annotation = "org.springframework.web.bind.annotation.ModelAttribute"
      assert bound(@form, [annotation], nil, [resolver]) == [{"form", @form, nil}]
    end
  end

  # The model attributes, as {name, type, heuristic}, of a handler with one
  # parameter.
  defp bound(type, annotations \\ [], generic \\ nil, extra \\ []) do
    spring = "org.springframework."
    artifact = %Element{id: "a", type: "artifact", key: "a", name: "a", source: "s"}

    handler = %Element{
      id: "handler",
      type: "function",
      key: "a.Controller#show()Ljava/lang/String;",
      name: "show",
      source: "s",
      parent: "a.Controller",
      attributes: %{
        "annotations" => [annotation(spring <> "web.bind.annotation.GetMapping")],
        "parameters" => [type],
        "generic_parameters" => [generic || type],
        "parameter_annotations" => [Enum.map(annotations, &annotation/1)]
      }
    }

    classes =
      [
        unit("a.Controller", %{"annotations" => [annotation(spring <> "stereotype.Controller")]}),
        unit(@form),
        unit("a.Status", %{"kind" => "enum", "super" => "java.lang.Enum"}),
        unit("a.Amount", %{"super" => "java.lang.Number"}),
        unit("a.Login", %{"interfaces" => ["java.security.Principal"]}),
        unit("a.Settings", %{"interfaces" => ["java.util.Map"]}),
        unit("a.Checked", %{
          "annotations" => [annotation(spring <> "validation.annotation.Validated")]
        }),
        unit("a.CurrentUser", %{
          "annotations" => [
            annotation("a.CurrentUser"),
            annotation(spring <> "security.core.annotation.AuthenticationPrincipal")
          ]
        })
      ] ++ extra

    java = Java.of(Java.base([artifact, handler | classes]), artifact)
    facts = Views.facts(java, classes, MapSet.new(["handler"]), fn _ -> {:error, :none} end)
    for m <- facts["handler"]["model"] || [], do: {m["name"], m["type"], m["heuristic"]}
  end

  defp unit(key, attributes \\ %{}),
    do: %Element{
      id: key,
      type: "unit",
      key: key,
      name: key,
      source: "s",
      parent: "a",
      attributes: Map.merge(%{"kind" => "class", "super" => "java.lang.Object"}, attributes)
    }

  defp annotation(type), do: %{"type" => type, "values" => %{}}

  test "texts other than view names never appear" do
    text = facts() |> CanonicalJson.encode!()
    refute text =~ "There was an error"
    refute text =~ "New Owner Created"
  end

  defp path(class), do: String.replace(class, ".", "/")

  defp binding_redirect,
    do:
      "Lorg/springframework/validation/BindingResult;" <>
        "Lorg/springframework/web/servlet/mvc/support/RedirectAttributes;)Ljava/lang/String;"

  defp update,
    do:
      "Lorg/springframework/validation/BindingResult;I" <>
        "Lorg/springframework/web/servlet/mvc/support/RedirectAttributes;)Ljava/lang/String;"
end
