# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.ResolverTest do
  use ExUnit.Case, async: true

  alias SdmapJs.Resolver

  defp resolver(files, configs \\ %{}, opts \\ []) do
    read = fn path ->
      if config = configs[path], do: {:ok, JSON.encode!(config)}, else: :error
    end

    Resolver.new(files, [tsconfig: "app/tsconfig.json", read: read] ++ opts)
  end

  defp to(resolver, source, from \\ "app/src/main.ts"),
    do: Resolver.resolve(resolver, from, source)

  defp options(options, more \\ %{}), do: Map.put(more, "compilerOptions", options)

  test "finds a file by its path, with or without its extension" do
    resolver =
      resolver(
        ~w(app/src/a.ts app/src/b.tsx app/src/c/index.ts app/src/c.d.ts
                          app/src/d.js app/src/e.mts app/src/f.service.ts app/src/~/g.ts app/h.ts)
      )

    for {source, path} <- [
          {"./a", "a.ts"},
          {"./a.js", "a.ts"},
          {"./a.ts", "a.ts"},
          {"./b", "b.tsx"},
          {"./c", "c.d.ts"},
          {"./c/", "c.d.ts"},
          {"./c/index", "c/index.ts"},
          {"./d", "d.js"},
          {"./e.mjs", "e.mts"},
          {"./f.service", "f.service.ts"},
          {"./~/g", "~/g.ts"},
          {"./d.js?worker", "d.js"}
        ],
        do: assert(to(resolver, source) == {:file, "app/src/" <> path}, source)

    assert to(resolver, "../h") == {:file, "app/h.ts"}

    for source <- ["./none", "../../../etc/passwd", "/a", "https://host/a.js", "./a.css"],
        do: assert(to(resolver, source) == nil, source)
  end

  test "follows the paths of the configuration, the longest start first" do
    files = ~w(app/src/lib/a.ts app/src/x/a.ts app/src/env.ts app/src/plain.ts)

    paths = %{
      "@lib/*" => ["none/*", "src/lib/*"],
      "@lib/x/*" => ["src/x/*"],
      "env" => ["src/env"]
    }

    resolver = resolver(files, %{"app/tsconfig.json" => options(%{"paths" => paths})})

    assert to(resolver, "@lib/a") == {:file, "app/src/lib/a.ts"}
    assert to(resolver, "@lib/x/a") == {:file, "app/src/x/a.ts"}
    assert to(resolver, "env") == {:file, "app/src/env.ts"}
    assert to(resolver, "@lib/none") == {:package, "@lib/none"}
    assert to(resolver, "src/plain") == {:package, "src"}

    resolver = resolver(files, %{"app/tsconfig.json" => options(%{"baseUrl" => "."})})
    assert to(resolver, "src/plain") == {:file, "app/src/plain.ts"}
  end

  test "a configuration takes over what those that it extends say" do
    configs = %{
      "app/tsconfig.json" => %{"extends" => ["../base", "../more.json", "@tools/config"]},
      "base.json" => options(%{"baseUrl" => "app", "paths" => %{"one" => ["src/one"]}}),
      "more.json" => options(%{"paths" => %{"two" => ["app/src/two"]}}, %{"extends" => "./base"})
    }

    resolver = resolver(~w(app/src/one.ts app/src/two.ts app/app/src/two.ts), configs)
    assert to(resolver, "one") == {:package, "one"}
    assert to(resolver, "two") == {:file, "app/app/src/two.ts"}
    assert to(resolver, "src/one") == {:file, "app/src/one.ts"}

    circle = %{"app/tsconfig.json" => %{"extends" => "./tsconfig.json"}}
    assert to(resolver([], circle), "a") == {:package, "a"}
  end

  test "finds the packages whose code is in the project" do
    files = ~w(libs/ui/src/public-api.ts libs/ui/testing/src/public_api.ts libs/ui/src/icons/a.ts
               libs/ui/src/b.ts libs/util/index.ts)

    exports = %{
      "." => %{"default" => "./src/public-api.ts"},
      "./icons/*" => ["./src/icons/*.ts"],
      "./b" => "./dist/b.js"
    }

    packages = %{
      "@shop/ui" => %{root: "libs/ui", object: %{"exports" => exports}, main: nil},
      "util" => %{root: "libs/util", object: %{}, main: nil},
      "main" => %{root: "libs/ui", object: %{}, main: "libs/ui/src/b.ts"}
    }

    resolver = resolver(files, %{}, packages: packages)
    assert to(resolver, "@shop/ui") == {:file, "libs/ui/src/public-api.ts"}
    assert to(resolver, "@shop/ui/icons/a") == {:file, "libs/ui/src/icons/a.ts"}
    assert to(resolver, "@shop/ui/testing") == {:file, "libs/ui/testing/src/public_api.ts"}
    assert to(resolver, "@shop/ui/b") == {:package, "@shop/ui"}
    assert to(resolver, "util") == {:file, "libs/util/index.ts"}
    assert to(resolver, "main") == {:file, "libs/ui/src/b.ts"}
    assert to(resolver, "@angular/core/testing") == {:package, "@angular/core"}
    assert to(resolver, "node:fs") == {:package, "node:fs"}
  end

  @tag catalog: [{"package.json", ["exports, imports, main, module, types"]}]
  test "a package without exports starts with its types, module or main" do
    files = ~w(a/types.d.ts a/module.js a/main.js)
    fields = %{"types" => "types.d.ts", "module" => "./module.js", "main" => "main.js"}

    for {left_out, expected} <- [
          {[], "a/types.d.ts"},
          {["types"], "a/module.js"},
          {["types", "module"], "a/main.js"}
        ] do
      package = %{root: "a", object: Map.drop(fields, left_out), main: nil}
      assert to(resolver(files, %{}, packages: %{"a" => package}), "a") == {:file, expected}
    end
  end

  test "takes the file that the build takes instead" do
    resolver =
      resolver(~w(app/src/env.ts), %{}, replaced: %{"app/src/env.ts" => "app/src/env.prod.ts"})

    assert to(resolver, "./env") == {:file, "app/src/env.prod.ts"}
  end
end
