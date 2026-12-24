defmodule JaRetrieval.EvaluationTest do
  use ExUnit.Case, async: true
  alias JaRetrieval.Evaluation

  @docs for {id, text, cx} <- [
              {"A", "あいう", nil},
              {"B", "かき", "A"},
              {"C", "さ", nil}
            ],
            do: %{id: id, kind: "case", text: text, counterexample_of: cx}

  defp query(overrides) do
    Map.merge(
      %{
        id: "Q1",
        category: "counterexample",
        split: "final",
        query: "元",
        reformulations: [],
        required: ["A", "B"],
        related: [],
        distractors: ["C"]
      },
      overrides
    )
  end

  defp row(rows, method, mode), do: Enum.find(rows, &(&1.method == method and &1.mode == mode))

  test "1回検索の指標" do
    {rows, failures} =
      Evaluation.run([query(%{})], fn _, "元" -> [{"C", 2}, {"B", 1}] end, @docs)

    assert failures == %{}
    assert length(rows) == 6

    assert %{
             query_id: "Q1",
             category: "counterexample",
             top10: ["C", "B"],
             hits: ["B"],
             missed: ["A"],
             found5: 1,
             found10: 1,
             total: 2,
             counter_found: 1,
             counter_total: 1,
             returned: 2,
             chars: 3
           } = row(rows, :s1, :single)
  end

  test "再検索は全順位を統合してから上位10件を採る" do
    # A は両方で11位。統合すると、片方だけの1位より上になる。
    filler = fn prefix -> for i <- 1..10, do: {"#{prefix}#{i}", 100 - i} end

    search = fn
      _, "元" -> filler.("x") ++ [{"A", 1}]
      _, "別" -> filler.("y") ++ [{"A", 1}]
    end

    docs =
      @docs ++
        for p <- ["x", "y"],
            i <- 1..10,
            do: %{id: "#{p}#{i}", kind: "case", text: "", counterexample_of: nil}

    {rows, _} = Evaluation.run([query(%{reformulations: ["別"]})], search, docs)
    assert row(rows, :s2, :single).hits == []
    assert hd(row(rows, :s2, :requery).top10) == "A"
  end

  test "言い直しがなければ、再検索の順位は1回検索と同じ" do
    {rows, _} = Evaluation.run([query(%{})], fn _, _ -> [{"C", 2}, {"B", 1}] end, @docs)
    assert row(rows, :s3, :single).top10 == row(rows, :s3, :requery).top10
  end

  test "例外を出した方式だけを失敗として記録する" do
    search = fn
      :s3, _ -> raise "接続が切れた"
      _, _ -> [{"A", 1}]
    end

    {rows, failures} = Evaluation.run([query(%{})], search, @docs)
    assert %{s3: reason} = failures
    assert reason =~ "接続が切れた"
    assert rows |> Enum.map(& &1.method) |> Enum.uniq() |> Enum.sort() == [:s1, :s2]
  end
end
