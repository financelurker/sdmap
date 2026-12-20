# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpringConfig.YamlTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSpringConfig.Yaml

  doctest SdmapSpringConfig.Yaml

  test "reads the keys of a typical Spring Boot configuration" do
    yaml = """
    # comment
    server:
      port: 8080          # inline comment
      servlet:
        context-path: /app
    spring:
      datasource:
        url: jdbc:mysql://db:3306/app
        password: "not-a-real-secret"
      jpa.hibernate.ddl-auto: update
      profiles:
        include:
        - metrics
        - tracing
    logging:
      level:
        "[org.example.web]": DEBUG
    app:
      description: >
        folded text: with a colon
        over two lines
      servers:
        - name: a
          url: http://a
        - name: b
    ---
    spring:
      config:
        activate:
          on-profile: dev
    server.port: 9090
    """

    assert Yaml.keys(yaml) ==
             {[
                "app.description",
                "app.servers",
                "logging.level[org.example.web]",
                "server.port",
                "server.servlet.context-path",
                "spring.config.activate.on-profile",
                "spring.datasource.password",
                "spring.datasource.url",
                "spring.jpa.hibernate.ddl-auto",
                "spring.profiles.include"
              ], []}
  end

  test "never returns values" do
    {keys, []} = Yaml.keys("a:\n  secret: hunter2\n  b: 'x: y'\n")
    assert keys == ["a.b", "a.secret"]
    refute Enum.any?(keys, &(&1 =~ "hunter2"))
  end

  test "reports and skips what it does not follow" do
    yaml = """
    base: &base
      timeout: 5
    service:
      <<: *base
      name: x
    ? complex
    : value
    \tbad: tab
    just a scalar line
    after: ok
    """

    assert Yaml.keys(yaml) ==
             {["after", "base.timeout", "service.name"],
              [{4, :merge_key}, {6, :complex_key}, {8, :tab_indent}, {9, :unknown}]}
  end

  test "limits the nesting depth" do
    deep = Enum.map_join(0..99, "\n", &(String.duplicate(" ", &1) <> "k#{&1}:"))
    {keys, problems} = Yaml.keys(deep <> " leaf")
    assert keys == []
    assert [{65, :too_deep}] = problems
  end

  property "never raises and returns sorted unique keys" do
    check all(
            text <-
              list_of(
                one_of([
                  constant("a:"),
                  constant("  b: 1"),
                  constant("- x"),
                  constant("---"),
                  constant("? k"),
                  constant("\"q\\\"k\": v"),
                  constant("<<: *x"),
                  string(:printable, max_length: 20)
                ]),
                max_length: 30
              )
              |> map(&Enum.join(&1, "\n"))
          ) do
      {keys, problems} = Yaml.keys(text)
      assert keys == keys |> Enum.uniq() |> Enum.sort()
      {entries, ^problems} = Yaml.entries(text)
      assert entries |> Enum.map(& &1.key) |> Enum.uniq() |> Enum.sort() == keys
      assert Enum.all?(problems, fn {n, _} -> is_integer(n) and n > 0 end)
    end
  end

  test "entries have values only for scalars on the key's own line" do
    yaml = """
    plain: some value # comment
    hash: a#b
    anchored: &a value
    tagged: !!str 42
    alias: *a
    block: |
      text
    folded: first
      second
    single: 'it''s'
    double: "tab\\there"
    broken: "open
    after: 'x' y
    empty:
    nul: null
    list:
      - a
    """

    {entries, []} = Yaml.entries(yaml)

    assert Map.new(entries, &{&1.key, &1.value}) == %{
             "plain" => "some value",
             "hash" => "a#b",
             "anchored" => "value",
             "tagged" => "42",
             "alias" => nil,
             "block" => nil,
             "folded" => nil,
             "single" => "it's",
             "double" => "tab\there",
             "broken" => nil,
             "after" => nil,
             "nul" => nil,
             "list" => nil
           }
  end
end
