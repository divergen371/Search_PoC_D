defmodule JaRetrieval.FixturesTest do
  use ExUnit.Case, async: true
  alias JaRetrieval.Fixtures

  @support "test/support/fixtures"
  @moduletag :tmp_dir

  @doc_a ~s({"id":"A","kind":"principle","text":"主張"})
  @doc_b ~s({"id":"B","kind":"case","text":"反例","counterexample_of":"A"})

  defp query(overrides \\ %{}) do
    %{
      id: "Q1",
      category: "short_ja",
      split: "tune",
      query: "主張",
      reformulations: [],
      required: ["A"],
      related: [],
      distractors: ["B"]
    }
    |> Map.merge(overrides)
    |> JSON.encode!()
  end

  defp load(dir, docs, queries) do
    File.write!(Path.join(dir, "corpus.jsonl"), Enum.join(docs, "\n"))
    File.write!(Path.join(dir, "queries.jsonl"), Enum.join(queries, "\n"))
    Fixtures.load!(dir)
  end

  defp assert_rejected(dir, docs, queries, pattern) do
    assert_raise ArgumentError, pattern, fn -> load(dir, docs, queries) end
  end

  test "正しいデータを読み込む" do
    %{docs: docs, queries: queries} = Fixtures.load!(@support)
    assert length(docs) == 8 and length(queries) == 8
    assert %{id: "T3", kind: "observation", counterexample_of: "T1"} = Enum.at(docs, 2)
    assert %{id: "T1", counterexample_of: nil} = hd(docs)
    assert %{category: "short_ja", split: "final", required: ["T8"]} = hd(queries)
  end

  test "重複IDを行番号付きで拒否し、空行は読み飛ばす", %{tmp_dir: dir} do
    assert_rejected(dir, [@doc_a, "", @doc_a], [query()], ~r/corpus\.jsonl:3: duplicate id/)

    assert_rejected(
      dir,
      [@doc_a, @doc_b],
      [query(), "", query()],
      ~r/queries\.jsonl:3: duplicate id/
    )
  end

  test "存在しない文書IDを拒否する", %{tmp_dir: dir} do
    for field <- [:required, :related, :distractors] do
      bad = query(%{field => ["Z"]})
      assert_rejected(dir, [@doc_a, @doc_b], [bad], ~r/queries\.jsonl:1: unknown document Z/)
    end

    bad_doc = ~s({"id":"C","kind":"case","text":"x","counterexample_of":"Z"})
    assert_rejected(dir, [@doc_a, bad_doc], [], ~r/corpus\.jsonl:2: unknown document Z/)
  end

  test "未知の値、壊れたJSON、項目の欠落を拒否する", %{tmp_dir: dir} do
    docs = [@doc_a, @doc_b]
    assert_rejected(dir, docs, [query(%{category: "x"})], ~r/unknown category x/)
    assert_rejected(dir, docs, [query(%{split: "x"})], ~r/unknown split x/)
    assert_rejected(dir, [~s({"id":"A","kind":"x","text":"t"})], [], ~r/unknown kind x/)
    assert_rejected(dir, docs, [query(), "{"], ~r/queries\.jsonl:2: invalid json/)
    assert_rejected(dir, [~s({"id":"A","kind":"case"})], [], ~r/corpus\.jsonl:1: missing text/)
    assert_rejected(dir, docs, [query(%{query: ""})], ~r/missing query/)
    assert_rejected(dir, docs, [query(%{related: "A"})], ~r/missing related/)

    assert_rejected(
      dir,
      docs,
      [query(%{reformulations: ["a", "b", "c"]})],
      ~r/too many reformulations/
    )
  end

  test "正解の件数を分類に合わせて検査する", %{tmp_dir: dir} do
    docs = [@doc_a, @doc_b]
    assert_rejected(dir, docs, [query(%{required: []})], ~r/required must not be empty/)
    assert_rejected(dir, docs, [query(%{category: "no_answer"})], ~r/required must be empty/)

    assert_rejected(
      dir,
      docs,
      [query(%{category: "counterexample", required: ["B"]})],
      ~r/claim and its counterexample/
    )

    assert load(dir, docs, [query(%{category: "counterexample", required: ["A", "B"]})])
  end

  test "本番用の件数と言い換えの条件を検査する", %{tmp_dir: dir} do
    problems = Fixtures.check_balance(Fixtures.load!(@support))
    assert "docs: expected 200, got 8" in problems
    assert "queries: expected 60, got 8" in problems
    assert "short_ja: expected 8 (tune 3), got 1 (tune 0)" in problems
    refute Enum.any?(problems, &(&1 =~ "U6"))

    data =
      load(dir, [@doc_a, @doc_b], [query(%{category: "paraphrase", distractors: []})])

    problems = Fixtures.check_balance(data)
    assert "Q1: paraphrase shares terms with A: 主張" in problems
    assert "Q1: distractors must not be empty" in problems
  end

  test "凍結後の変更を検出する", %{tmp_dir: dir} do
    load(dir, [@doc_a], [])
    refute Fixtures.frozen?(dir)
    Fixtures.write_digest!(dir)
    assert Fixtures.frozen?(dir)
    File.write!(Path.join(dir, "corpus.jsonl"), String.replace(@doc_a, "主張", "主帳"))
    refute Fixtures.frozen?(dir)
  end

  test "条件を満たさないデータは freeze できない", %{tmp_dir: dir} do
    load(dir, [@doc_a, @doc_b], [query()])

    assert_raise Mix.Error, ~r/docs: expected 200, got 2/, fn ->
      Mix.Tasks.Ja.Fixtures.run(["freeze", "--dir", dir])
    end

    refute Fixtures.frozen?(dir)
  end
end
