# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.ViewsTest do
  use ExUnit.Case, async: true

  import SdmapSpring.TestHelper

  alias SdmapSpec.CanonicalJson
  alias SdmapSpring.Analyzer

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

    assert Enum.all?(f[@owners <> "initFindForm()Ljava/lang/String;"]["views"], & &1["heuristic"])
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
             %{"name" => "owner", "source" => "parameter", "heuristic" => true},
             %{"name" => "pet", "source" => "code", "line" => 44},
             %{
               "name" => "types",
               "source" => "method",
               "type" => "java.util.Collection",
               "generic_type" => "java.util.Collection<io.sdmap.mvc.owner.PetType>"
             }
           ] = f[init_pet]["model"]

    visit = @visits <> "initNewVisitForm(ILjava/util/Map;)Ljava/lang/String;"
    assert model(f, visit) == [{"visit", "code", "io.sdmap.mvc.owner.Visit"}]

    new_visit =
      @visits <>
        "processNewVisitForm(L#{path(@owner)};ILio/sdmap/mvc/owner/Visit;" <>
        "Lorg/springframework/validation/BindingResult;)Ljava/lang/String;"

    assert [
             %{"name" => "owner", "source" => "parameter", "heuristic" => true},
             %{"name" => "visit", "source" => "parameter", "heuristic" => true}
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
