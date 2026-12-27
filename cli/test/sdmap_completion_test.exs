# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCompletionTest do
  use ExUnit.Case, async: true

  @shell_dir Path.expand("../shell", __DIR__)
  @completion Path.join(@shell_dir, "sdmap-completion.sh")

  @moduletag :tmp_dir

  # Sources the completion in a fresh Bash, completes `line` (the cursor at
  # its end) in `dir` and returns the candidates, sorted.
  defp complete(line, dir, path \\ nil) do
    words =
      if String.ends_with?(line, " "), do: String.split(line) ++ [""], else: String.split(line)

    quoted = Enum.map_join(words, " ", &("'" <> &1 <> "'"))

    script = """
    source '#{@completion}'
    COMP_WORDS=(#{quoted})
    COMP_CWORD=#{length(words) - 1}
    _sdmap_complete 2>/dev/null
    printf '%s\\n' "${COMPREPLY[@]}"
    """

    env = if path, do: [{"PATH", path <> ":" <> System.get_env("PATH")}], else: []
    {out, 0} = System.cmd("bash", ["--norc", "--noprofile", "-c", script], cd: dir, env: env)
    out |> String.split("\n", trim: true) |> Enum.sort()
  end

  test "the completion offers exactly the commands of the CLI", %{tmp_dir: dir} do
    assert complete("sdmap ", dir) == Enum.sort(SdmapCli.commands())
  end

  test "commands, options and configuration files are completed", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "sdmap.json"), "{}")
    File.write!(Path.join(dir, "notes.txt"), "")
    File.mkdir!(Path.join(dir, "conf"))

    assert complete("sdmap r", dir) == ["run"]
    assert complete("sdmap run --c", dir) == ["--config"]

    assert complete("sdmap build -", dir) == [
             "--config",
             "--details",
             "--help",
             "--no-cache",
             "--verbose"
           ]

    assert complete("sdmap acquire -", dir) == ["--config", "--details", "--help", "--verbose"]
    assert complete("sdmap clean -", dir) == ["--config", "--help"]
    assert complete("sdmap cl", dir) == ["clean"]

    assert complete("sdmap query ", dir) == [
             "chain",
             "entries",
             "family",
             "find",
             "impact",
             "links",
             "path",
             "show",
             "similar",
             "views"
           ]

    assert complete("sdmap query --format json l", dir) == ["links"]
    assert complete("sdmap query links x ", dir) == []
    assert complete("sdmap query links x --format ", dir) == ["json", "text"]
    assert complete("sdmap query links x --direction ", dir) == ["both", "in", "out"]
    assert complete("sdmap query find x --l", dir) == ["--limit"]
    assert complete("sdmap version -", dir) == ["--help"]
    assert complete("sdmap run --config ", dir) == ["conf", "sdmap.json"]
    assert complete("sdmap --verbose b", dir) == ["build"]
    assert complete("sdmap build --config sdmap.json --verbose ", dir) == []
    assert complete("sdmap diagram ", dir) == ["sequence", "structure"]
    assert complete("sdmap diagram --depth 2 s", dir) == ["sequence", "structure"]
    assert complete("sdmap diagram --depth 2 st", dir) == ["structure"]
    assert complete("sdmap diagram sequence ", dir) == []
    assert complete("sdmap diagram sequence x --d", dir) == ["--depth"]

    assert complete("sdmap di", dir) == ["diagnose", "diagram"]
    assert complete("sdmap diagnose ", dir) == ["map"]
    assert complete("sdmap diagnose --seed 7 m", dir) == ["map"]
    assert complete("sdmap diagnose map ", dir) == []
    assert complete("sdmap diagnose map --seed ", dir) == []
    assert complete("sdmap diagnose map --sl", dir) == ["--slowdown"]

    assert complete("sdmap diagnose -", dir) == [
             "--browser",
             "--config",
             "--help",
             "--output",
             "--seed",
             "--slowdown",
             "--steps"
           ]

    assert complete("sdmap diagram -", dir) == [
             "--config",
             "--depth",
             "--help",
             "--no-cache",
             "--similar",
             "--structures",
             "--verbose",
             "--view"
           ]
  end

  test "--view completes the names of the views from the cache", %{tmp_dir: dir} do
    File.write!(Path.join(dir, "sdmap.json"), "{}")
    File.mkdir_p!(Path.join(dir, "sdmap/cache"))
    File.write!(Path.join(dir, "sdmap/cache/views.txt"), "augmented\ncode\n")
    File.mkdir_p!(Path.join(dir, "other/sdmap/cache"))
    # Lines that are no view names are left out.
    File.write!(Path.join(dir, "other/sdmap/cache/views.txt"), "spring\nBad Name\n$(x)\n\nweb\n")

    assert complete("sdmap query entries --view ", dir) == ["augmented", "code"]
    assert complete("sdmap query entries --view c", dir) == ["code"]
    assert complete("sdmap diagram sequence x --view a", dir) == ["augmented"]

    assert complete("sdmap query --config other/sdmap.json find x --view ", dir) == [
             "spring",
             "web"
           ]

    assert complete("sdmap query find x --view w --config other/sdmap.json", dir) == []
    assert complete("sdmap query find x --config other/sdmap.json --view w", dir) == ["web"]
    assert complete("sdmap query --view code ", dir) |> Enum.member?("views")
  end

  test "--view asks sdmap query views without the file in the cache", %{tmp_dir: dir} do
    bin = Path.join(dir, "bin")
    File.mkdir_p!(bin)
    fake = Path.join(bin, "sdmap")

    File.write!(fake, """
    #!/bin/sh
    [ "$*" = "query views" ] && echo default && exit
    [ "$*" = "query views --config conf/sdmap.json" ] || exit 2
    printf 'main\\tlayers none\\tabstractions none\\nextra\\tlayers a\\tabstractions none\\n'
    """)

    File.chmod!(fake, 0o755)

    assert complete("sdmap query entries --config conf/sdmap.json --view ", dir, bin) == [
             "extra",
             "main"
           ]

    # Without --config, sdmap finds the configuration itself.
    assert complete("sdmap query entries --view ", dir, bin) == ["default"]

    # Without sdmap, nothing.
    assert complete("sdmap query entries --view ", dir) == []
  end

  # Completes `line` (the cursor at its end) as Bash would, with COMP_LINE
  # and COMP_POINT; `words` are COMP_WORDS, split as Bash splits them (at
  # a colon, for example). Returns the candidates in their order.
  defp complete_line(line, words, dir, path) do
    quoted = Enum.map_join(words, " ", &("'" <> String.replace(&1, "'", ~S('\'')) <> "'"))

    script = """
    source '#{@completion}'
    COMP_LINE="$1"
    COMP_POINT=${#COMP_LINE}
    COMP_WORDS=(#{quoted})
    COMP_CWORD=#{length(words) - 1}
    _sdmap_complete 2>/dev/null
    printf '%s\n' "${COMPREPLY[@]}"
    """

    {out, 0} =
      System.cmd("bash", ["--norc", "--noprofile", "-c", script, "bash", line],
        cd: dir,
        env: [{"PATH", path <> ":/usr/bin:/bin"}]
      )

    String.split(out, "\n", trim: true)
  end

  # A stand-in for the installed sdmap: it notes its arguments and answers
  # sdmap query complete.
  defp fake_sdm(dir) do
    bin = Path.join(dir, "bin")
    File.mkdir_p!(bin)
    fake = Path.join(bin, "sdmap")

    File.write!(fake, """
    #!/bin/sh
    printf '%s\n' "$*" >> "$(dirname "$0")/calls"
    [ "$1 $2" = "query complete" ] || exit 2
    case "$3" in
      own*) printf 'OwnerController\nOwnerService\n' ;;
      "new C"* | "new c"*) printf 'new CleanupJob()\n' ;;
      org*) printf 'org.x.A\norg.x.B\n# 300 results, showing 2; common prefix:\torg.x.\n' ;;
      O) printf 'Owner\n# 300 results, showing 1; common prefix:\to\n' ;;
      unit:*) printf 'unit:org.x.Foo\n' ;;
      it*) printf "it's\n" ;;
    esac
    """)

    File.chmod!(fake, 0o755)
    {bin, Path.join(bin, "calls")}
  end

  defp calls(file), do: if(File.exists?(file), do: File.read!(file), else: "")

  test "the element of a query or diagram is completed by sdmap query complete", %{tmp_dir: dir} do
    {bin, calls} = fake_sdm(dir)
    words = &(String.split(&1) ++ if(String.ends_with?(&1, " "), do: [""], else: []))
    complete = fn line -> complete_line(line, words.(line), dir, bin) end

    assert complete.("sdmap query impact own") == ["OwnerController", "OwnerService"]
    assert calls(calls) == "query complete own\n"

    for line <- [
          "sdmap query show own",
          "sdmap query links own",
          "sdmap query chain own",
          "sdmap query similar own",
          "sdmap query family own",
          "sdmap query path own",
          "sdmap query path own own",
          "sdmap --verbose query --format json impact --depth 2 own",
          "sdmap diagram sequence own",
          "sdmap diagram structure own"
        ] do
      assert complete.(line) == ["OwnerController", "OwnerService"], line
    end

    # --view and --config go with it.
    File.rm!(calls)
    assert complete.("sdmap query impact --view code own") == ["OwnerController", "OwnerService"]

    assert complete.("sdmap --config conf/sdmap.json diagram sequence own") ==
             ["OwnerController", "OwnerService"]

    assert calls(calls) ==
             "query complete own --view code\nquery complete own --config conf/sdmap.json\n"

    # Not where no element goes.
    File.rm!(calls)

    for line <- [
          "sdmap query find own",
          "sdmap query impact own own",
          "sdmap query path own own own",
          "sdmap query views own",
          "sdmap query impact x --limit own",
          "sdmap diagram own",
          "sdmap build own"
        ] do
      assert complete.(line) == [], line
    end

    assert calls(calls) == ""
    assert complete.("sdmap query impact x --l") == ["--limit"]
    assert complete.("sdmap query impact --format j") == ["json"]
    assert complete.("sdmap query i") == ["impact"]
  end

  test "references are inserted as the shell needs them", %{tmp_dir: dir} do
    {bin, _calls} = fake_sdm(dir)

    # Escaped, or in the quotes the word opened.
    assert complete_line(
             "sdmap query show new\\ C",
             ["sdmap", "query", "show", "new\\ C"],
             dir,
             bin
           ) ==
             ["new\\ CleanupJob\\(\\)"]

    assert complete_line(
             "sdmap query show 'new C",
             ["sdmap", "query", "show", "'new C"],
             dir,
             bin
           ) ==
             ["'new CleanupJob()"]

    assert complete_line(
             ~S(sdmap query show "new C),
             ["sdmap", "query", "show", ~S("new C)],
             dir,
             bin
           ) ==
             [~S{"new CleanupJob()}]

    assert complete_line("sdmap query show it", ["sdmap", "query", "show", "it"], dir, bin) ==
             [~S(it\'s)]

    # Bash ends a word at a colon: only what follows it is replaced.
    assert complete_line(
             "sdmap query show unit:o",
             ["sdmap", "query", "show", "unit", ":", "o"],
             dir,
             bin
           ) ==
             ["org.x.Foo"]

    # Too many to list: as far as they all agree, if that is further.
    assert complete_line("sdmap query show org", ["sdmap", "query", "show", "org"], dir, bin) ==
             ["org.x."]

    assert complete_line("sdmap query show O", ["sdmap", "query", "show", "O"], dir, bin) == []
  end

  test "without sdmap, elements are not completed", %{tmp_dir: dir} do
    empty = Path.join(dir, "empty")
    File.mkdir_p!(empty)

    assert complete_line("sdmap query show own", ["sdmap", "query", "show", "own"], dir, empty) ==
             []
  end

  test "the function of sdmap.sh answers too, with a hint once", %{tmp_dir: dir} do
    # Without a server, the function of sdmap.sh starts a container.
    script = """
    source '#{@completion}'
    sdmap() { echo "started: $*" >&2; [ "$1 $2 $3" = "query complete own" ] && echo OwnerService; }
    COMP_LINE='sdmap query show own'
    COMP_POINT=${#COMP_LINE}
    COMP_WORDS=(sdmap query show own)
    COMP_CWORD=3
    _sdmap_complete
    _sdmap_complete
    printf '%s\n' "${COMPREPLY[@]}"
    """

    {out, 0} =
      System.cmd("bash", ["--norc", "--noprofile", "-c", script], cd: dir, stderr_to_stdout: true)

    # The hint comes once, then the line again; what sdmap writes to standard
    # error stays off the terminal.
    assert out ==
             "\nsdmap: without the server, completing elements is slow: " <>
               "sdmap server start\nsdmap query show own" <> "OwnerService\n"
  end

  test "init completes the engine and add a folder, once", %{tmp_dir: dir} do
    File.mkdir_p!(Path.join(dir, "shop"))
    assert complete("sdmap init --engine ", dir) == ~w(docker native podman)
    assert complete("sdmap add sh", dir) == ["shop"]
    assert complete("sdmap add --name x sh", dir) == ["shop"]
    assert complete("sdmap add shop ", dir) == []
  end

  test "help completes the command to explain, once", %{tmp_dir: dir} do
    assert complete("sdmap help ", dir) == Enum.sort(SdmapCli.commands())
    assert complete("sdmap help q", dir) == ["query"]
    assert complete("sdmap help query ", dir) == []
  end

  test "the options completed for each command are those its help lists", %{tmp_dir: dir} do
    for command <- SdmapCli.commands() -- ["update", "help"] do
      expected = command |> SdmapCli.Help.options() |> List.delete("-h") |> Enum.sort()
      assert complete("sdmap #{command} --", dir) == expected, command
    end
  end

  test "sdmap.sh loads the completion" do
    script = "source '#{Path.join(@shell_dir, "sdmap.sh")}'; complete -p sdmap"

    assert {"complete -F _sdmap_complete sdmap\n", 0} =
             System.cmd("bash", ["--norc", "-c", script])
  end
end
