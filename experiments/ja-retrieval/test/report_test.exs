defmodule JaRetrieval.ReportTest do
  use ExUnit.Case, async: true
  alias JaRetrieval.Report

  @ok %{
    s1_index: %{checked: 2, mismatches: [], index_used: 1},
    s2_index: %{checked: 2, mismatches: []},
    s2_index_forced: %{checked: 2, mismatches: [], index_used: 2}
  }

  defp row(overrides) do
    Map.merge(
      %{
        query_id: "Q1",
        category: "typo",
        method: :s1,
        mode: :single,
        top10: ["A"],
        hits: ["A"],
        missed: [],
        found5: 1,
        found10: 1,
        total: 1,
        counter_found: 0,
        counter_total: 0,
        returned: 1,
        chars: 10
      },
      overrides
    )
  end

  defp bench_row do
    %{
      size: 1000,
      method: :s2_index,
      p50: 1.0,
      p95: 2.5,
      db_ms_p50: 0.5,
      db_ms_p95: 0.6,
      fetch_p50: 0.7,
      fetch_p95: 0.8,
      score_p50: 0.1,
      score_p95: 0.2,
      candidates_p50: 40,
      candidates_max: 900,
      queries: 40,
      index_used: 6,
      prep_ms: 12.0,
      index_ms: 3.0,
      index_bytes: 2048
    }
  end

  defp render(overrides) do
    %{
      env: %{"PostgreSQL" => "16.1", "コミット" => "abc"},
      fidelity: @ok,
      rows: [row(%{})],
      failures: %{},
      bench: [bench_row()]
    }
    |> Map.merge(overrides)
    |> Report.render()
  end

  test "割合に実数を添え、分母0は — とする" do
    rows = [
      row(%{total: 10, found5: 6, found10: 7}),
      row(%{query_id: "Q2", category: "no_answer", total: 0, found5: 0, found10: 0, returned: 4})
    ]

    text = render(%{rows: rows})
    assert text =~ "7/10 (70%)"
    assert text =~ "6/10 (60%)"
    assert text =~ "| 言い換え | — |"
    # 該当なしは再現率の合計に入らず、返却件数に出る。
    assert text =~ "| 合計 | 7/10 (70%) |"
    assert text =~ ~r/該当なし.*4/
  end

  test "失敗した方式は 0% ではなく未測定と示す" do
    text = render(%{failures: %{s3: "接続が切れた"}})
    assert text =~ "S3: 未測定（接続が切れた）"
    assert text =~ "| 合計 | 1/1 (100%) | — | 未測定 |"
    # 失敗した方式を「漏れた」と数えない。
    refute text =~ "S3で漏れた"
    refute text =~ "S3だけ"
  end

  test "方式ごとの差と、漏れた質問を示す" do
    rows = [
      row(%{method: :s1}),
      row(%{method: :s2, hits: ["B"], missed: ["A"], total: 2}),
      row(%{method: :s3, hits: [], missed: ["A", "B"], found10: 0, total: 2})
    ]

    text = render(%{rows: rows})
    assert text =~ "S1だけ: Q1→A"
    assert text =~ "S2だけ: Q1→B"
    assert text =~ "S3だけ: なし"
    assert text =~ "S2で見つかり、S3で漏れた: Q1→B"
    assert text =~ "| Q1 | 誤字 | S3 | A, B |"
  end

  test "速度と内訳、候補件数を示す" do
    text = render(%{})
    assert text =~ "| 1000 | S2（索引あり） | 1.0 | 2.5 |"
    assert text =~ "900 (90%)"
    assert text =~ "6/40 (15%)"
  end

  test "忠実度の照合で、実際に索引を使った質問の数を示す" do
    text = render(%{})
    assert text =~ "| S1（索引あり） | 2 | 1/2 (50%) | 0 | 合格 |"
    assert text =~ "| S2（索引あり） | 2 | — | 0 | 合格 |"
    assert text =~ "| S2（索引を強制） | 2 | 2/2 (100%) | 0 | 合格 |"
  end

  test "忠実度が不合格なら速度を示さない" do
    bad =
      put_in(@ok.s2_index.mismatches, [{"質問", %{missing: ["A"], extra: [], first_difference: 0}}])

    text = render(%{fidelity: bad})
    assert text =~ "忠実度が不合格のため非表示"
    assert text =~ "質問"
    refute text =~ "6/40"
  end

  test "測定しなかった節は未測定と示す" do
    text = render(%{rows: :not_measured, bench: :not_measured})
    assert text =~ ~r/## 想起の有用性\n\n未測定/
    assert text =~ ~r/## 速度\n\n未測定/
  end
end
