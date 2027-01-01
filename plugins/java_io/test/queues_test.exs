# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo.QueuesTest do
  use ExUnit.Case, async: true

  import SdmapJavaIo.TestHelper

  alias SdmapJavaIo.{Analyzer, Queues}

  Code.require_file("../../../spec/test/support/dead_step.ex", __DIR__)

  setup_all do
    input = input()
    {:ok, files} = Analyzer.analyze(input)

    input = %{
      input
      | elements: input.elements ++ files.elements,
        links: input.links ++ files.links
    }

    assert Queues.applies?(input)
    {:ok, c} = Queues.analyze(input)
    %{input: input, c: c}
  end

  # The uses of a queue: link type, method and what makes it only possible.
  defp uses(%{input: input, c: c}, queue) do
    by_id = by_id(input, c)

    for l <- c.links, by_id[l.to].name == queue do
      possible? = l.attributes["runs"] == "possible" or l.attributes["heuristic"] == true
      {l.type, method(by_id[l.from]), if(possible?, do: :possible, else: :sure)}
    end
    |> Enum.sort()
  end

  # What the link of the one that listens to a queue names.
  defp named(%{input: input, c: c}, queue, attribute) do
    by_id = by_id(input, c)
    [link] = for %{type: "listens"} = l <- c.links, by_id[l.to].name == queue, do: l

    for {id, ids} <- link.attributes[attribute] || %{},
        into: %{},
        do: {method(by_id[id]), ids |> Enum.map(&method(by_id[&1])) |> Enum.sort()}
  end

  defp by_id(input, c), do: Map.new(input.elements ++ c.elements, &{&1.id, &1})

  defp method(%{key: "io.sdmap.files." <> key}), do: key |> String.split("(") |> hd()
  defp method(contract), do: contract.name

  test "who puts in and who works with what is taken", context do
    assert uses(context, "Queues.waiting") == [
             {"listens", "Packer#run", :sure},
             {"publishes", "Queues#place", :sure}
           ]

    for {queue, taker} <- [
          {"drained", "drain"},
          {"polled", "poll"},
          {"deque", "first"},
          # `next()` only returns what it takes.
          {"helped", "help"},
          {"inLambda", "lambda$lambda$0"}
        ] do
      assert uses(context, "Kinds.#{queue}") == [
               {"listens", "Kinds##{taker}", :sure},
               {"publishes", "Kinds#fill", :sure}
             ]
    end

    assert uses(context, "Retrying.work") == [
             {"listens", "Retrying#run", :sure},
             {"publishes", "Retrying#add", :sure},
             # What failed goes back into the queue, in a `catch`.
             {"publishes", "Retrying#run", :sure}
           ]
  end

  test "one of several queues, or one of several that take, is only possible", context do
    for {queue, taker} <- [{"red", "takeRed"}, {"blue", "takeBlue"}] do
      assert uses(context, "Several.#{queue}") == [
               {"listens", "Several##{taker}", :sure},
               {"publishes", "Sender#send", :possible}
             ]
    end

    assert uses(context, "Several.shared") == [
             {"listens", "Several#one", :possible},
             {"listens", "Several#other", :possible},
             {"publishes", "Several#share", :sure}
           ]
  end

  test "an answer comes back in a queue of its own", context do
    assert uses(context, "Asking.jobs") == [
             {"listens", "Asking#answer", :sure},
             {"publishes", "Asking#ask", :sure}
           ]

    assert uses(context, "Asking.Job.back") == [
             {"listens", "Asking#ask", :sure},
             {"publishes", "Asking#answer", :sure}
           ]

    # The question was put before the answer is taken.
    assert named(context, "Asking.Job.back", "uses") == %{"Asking#ask" => []}
  end

  test "only what may run after the object is taken belongs to the message", context do
    assert named(context, "Queues.waiting", "calls") == %{
             "Packer#run" => ["Packer#failed", "Packer#pack"]
           }

    assert named(context, "Queues.waiting", "uses") == %{"Packer#run" => []}
    assert named(context, "Kinds.polled", "calls") == %{}
    assert named(context, "Kinds.polled", "uses") == %{}
  end

  test "a queue in the field of another object is that of its class", context do
    # `Sinker` has a field `jobs`, too, which only it uses.
    assert uses(context, "Sinking.jobs") == [
             {"listens", "Sinking#work", :sure},
             {"publishes", "Sinker#job", :sure}
           ]
  end

  test "who gets the elements of a sink", context do
    # The only function of a chain listens itself, and before `tryEmitNext` returns.
    assert uses(context, "Sinking.one") == [
             {"listens", "Sinking#first", :sure},
             {"publishes", "Sinker#one", :sure}
           ]

    assert synchronous?(context, "Sinking.one")

    # Of several, the method that builds the chain knows their order. What else it does
    # belongs to no element.
    assert [{"listens", "Sinking#start", :sure} | _] = uses(context, "Sinking.chain")

    assert named(context, "Sinking.chain", "calls") == %{
             "Sinking#start" => ["Sinking#first", "Sinking#lambda$start$0"]
           }

    assert named(context, "Sinking.chain", "uses") == %{"Sinking#start" => []}
    assert synchronous?(context, "Sinking.chain")

    # `publishOn` hands it to another thread.
    assert [{"listens", "Sinking#first", :sure} | _] = uses(context, "Sinking.late")
    refute synchronous?(context, "Sinking.late")

    # No one subscribes, or it is not known who does.
    assert uses(context, "Sinking.cold") == [{"publishes", "Sinker#others", :sure}]
    assert [{"listens", "Sinking#first", :possible} | _] = uses(context, "Sinking.given")
  end

  defp synchronous?(%{input: input, c: c}, sink) do
    by_id = by_id(input, c)
    [link] = for %{type: "listens"} = l <- c.links, by_id[l.to].name == sink, do: l
    link.attributes["synchronous"] == true
  end

  test "a pool, a queue of one method or thread, and tasks are no hand-over", %{c: c} do
    assert c.elements |> Enum.map(& &1.name) |> Enum.sort() ==
             ~w(Asking.Job.back Asking.jobs Kinds.deque Kinds.drained Kinds.helped Kinds.inLambda) ++
               ~w(Kinds.polled Queues.waiting Retrying.work Several.blue Several.red Several.shared Sinker.jobs) ++
               ~w(Sinking.chain Sinking.cold Sinking.given Sinking.jobs Sinking.late Sinking.one)
  end

  test "the channel is that of the application, named after the field", %{c: c} do
    channel = Enum.find(c.elements, &(&1.name == "Asking.Job.back"))

    assert %{"technology" => "queue", "concept" => "message", "namespace" => "io.sdmap:file-app"} =
             contract = channel.attributes["contract"]

    assert contract["address"] == "io.sdmap.files.Asking$Job#back"
  end

  test "a method where too many queues are possible says so", %{input: input, c: c} do
    assert [%{element: id, attributes: %{"diagnostics" => [note]}}] = c.enrichments
    assert method(by_id(input, c)[id]) == "Many#put"
    assert %{"code" => "open_queue", "analyzer" => "java_queue", "line" => _} = note
  end

  test "a step that never runs changes nothing of what follows it", %{input: input} = context do
    input = %{input | elements: SdmapTest.DeadStep.insert(input.elements)}
    {:ok, c} = Queues.analyze(input)
    moved = %{input: input, c: c}

    for %{type: "channel", name: queue} <- context.c.elements do
      assert uses(moved, queue) == uses(context, queue)
    end

    for queue <- ["Queues.waiting", "Asking.Job.back"], attribute <- ["calls", "uses"] do
      assert named(moved, queue, attribute) == named(context, queue, attribute)
    end

    lines = fn c -> for l <- c.links, do: {l.type, l.from, l.to, l.attributes["lines"]} end
    assert lines.(c) == lines.(context.c)
  end

  test "the order of the input changes nothing", %{input: input, c: c} do
    for seed <- 1..5 do
      :rand.seed(:exsss, seed)
      input = %{input | elements: Enum.shuffle(input.elements), links: Enum.shuffle(input.links)}
      {:ok, again} = Queues.analyze(input)

      assert sorted(again) == sorted(c)
    end
  end

  defp sorted(c), do: {Enum.sort(c.elements), Enum.sort(c.links), Enum.sort(c.enrichments)}

  test "takes no options" do
    assert Queues.validate_options(%{}) == :ok

    assert Queues.validate_options(%{"a" => 1}) ==
             {:error, [{"/a", "is not an option of the java_queue analyzer"}]}
  end
end
