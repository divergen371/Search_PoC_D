defmodule JaRetrieval.Report do
  @moduledoc "測定結果を Markdown にする。"

  alias JaRetrieval.Fidelity

  @methods [:s1, :s2, :s3]
  @names %{
    s1: "S1",
    s2: "S2",
    s3: "S3",
    s1_index: "S1（索引あり）",
    s2_index: "S2（索引あり）",
    s1_index_forced: "S1（索引を強制）",
    s2_index_forced: "S2（索引を強制）"
  }
  @categories [
    {"short_ja", "短い日本語"},
    {"identifier", "識別子・エラー名"},
    {"mixed", "日英混在"},
    {"variant", "表記揺れ"},
    {"typo", "誤字"},
    {"paraphrase", "言い換え"},
    {"counterexample", "反例"}
  ]
  @modes [single: "1回検索", requery: "再検索あり"]

  @spec render(map) :: String.t()
  def render(%{env: env, fidelity: fidelity, rows: rows, failures: failures, bench: bench}) do
    [
      "# 日本語検索実験の測定結果",
      "## 環境",
      table(["項目", "値"], env |> Enum.sort() |> Enum.map(&Tuple.to_list/1)),
      "## 索引の忠実度",
      fidelity(fidelity),
      "## 想起の有用性",
      usefulness(rows, failures),
      "## 速度",
      bench(bench, Fidelity.passed?(fidelity))
    ]
    |> List.flatten()
    |> Enum.join("\n\n")
    |> Kernel.<>("\n")
  end

  defp fidelity(results) do
    rows =
      for {method, result} <- Enum.sort(results) do
        verdict = if result.mismatches == [], do: "合格", else: "**不合格**"
        used = if n = result[:index_used], do: ratio(n, result.checked), else: "—"
        [@names[method], result.checked, used, length(result.mismatches), verdict]
      end

    details =
      for {method, %{mismatches: mismatches}} <- Enum.sort(results),
          {query, detail} <- mismatches,
          do: "- #{@names[method]} 「#{query}」: #{inspect(detail)}"

    [table(["経路", "照合した質問", "索引を使った質問", "不一致", "判定"], rows) | join_lines(details)]
  end

  defp usefulness(:not_measured, _failures), do: "未測定"

  defp usefulness(rows, failures) do
    failed =
      for {method, reason} <- Enum.sort(failures), do: "- #{@names[method]}: 未測定（#{reason}）"

    join_lines(failed) ++
      for {mode, title} <- @modes, in_mode = Enum.filter(rows, &(&1.mode == mode)) do
        [
          "### #{title}",
          "Recall@10",
          recall_table(in_mode, failures, :found10),
          "Recall@5",
          recall_table(in_mode, failures, :found5),
          "その他の指標",
          other_table(in_mode, failures),
          differences(in_mode, @methods -- Map.keys(failures)),
          "見つからなかった正解（上位10件）",
          missed_table(in_mode)
        ]
      end
  end

  defp recall_table(rows, failures, key) do
    by_category =
      for {category, name} <- @categories do
        in_category = Enum.filter(rows, &(&1.category == category))
        [name | per_method(in_category, failures, &ratio(sum(&1, key), sum(&1, :total)))]
      end

    total = ["合計" | per_method(rows, failures, &ratio(sum(&1, key), sum(&1, :total)))]
    table(["分類" | method_names()], by_category ++ [total])
  end

  defp other_table(rows, failures) do
    {no_answer, answerable} = Enum.split_with(rows, &(&1.category == "no_answer"))

    table(["指標" | method_names()], [
      [
        "正解がすべて上位10件に入った質問"
        | per_method(answerable, failures, fn group ->
            ratio(Enum.count(group, &(&1.missed == [])), length(group))
          end)
      ],
      [
        "反例の再現率@10"
        | per_method(rows, failures, &ratio(sum(&1, :counter_found), sum(&1, :counter_total)))
      ],
      [
        "該当なしでの返却件数（1問平均）"
        | per_method(no_answer, failures, &average(&1, :returned))
      ],
      ["上位10件の文字数（1問平均）" | per_method(rows, failures, &average(&1, :chars))]
    ])
  end

  defp per_method(rows, failures, fun) do
    for method <- @methods do
      if is_map_key(failures, method),
        do: "未測定",
        else: rows |> Enum.filter(&(&1.method == method)) |> fun.()
    end
  end

  defp differences(rows, measured) do
    found =
      Map.new(measured, fn method ->
        {method,
         for(row <- rows, row.method == method, id <- row.hits, do: "#{row.query_id}→#{id}")}
      end)

    only =
      for method <- measured do
        others = found |> Map.delete(method) |> Map.values() |> List.flatten()
        "- #{@names[method]}だけ: #{listing(found[method] -- others)}"
      end

    pairs =
      for {a, b} <- [s1: :s2, s2: :s1, s2: :s3],
          a in measured,
          b in measured,
          do: "- #{@names[a]}で見つかり、#{@names[b]}で漏れた: #{listing(found[a] -- found[b])}"

    ["方式ごとの差（質問→正解）" | join_lines(only ++ pairs)]
  end

  defp missed_table(rows) do
    names = Map.new(@categories)

    case for(
           row <- Enum.sort_by(rows, &{&1.query_id, &1.method}),
           row.missed != [],
           do: [
             row.query_id,
             names[row.category],
             @names[row.method],
             Enum.join(row.missed, ", ")
           ]
         ) do
      [] -> "なし"
      missed -> table(["質問", "分類", "方式", "漏れた正解"], missed)
    end
  end

  defp bench(_rows, false), do: "忠実度が不合格のため非表示"
  defp bench(:not_measured, true), do: "未測定"

  defp bench(rows, true) do
    [
      "単位はミリ秒。「合計」は取得と採点の和。「DB内」は別に実行した `EXPLAIN (ANALYZE)` の値。",
      table(
        ["件数", "経路", "合計 p50", "合計 p95"] ++
          ["DB内 p50", "DB内 p95", "取得 p50", "取得 p95", "採点 p50", "採点 p95"],
        for r <- rows do
          times =
            [r.p50, r.p95, r.db_ms_p50, r.db_ms_p95] ++
              [r.fetch_p50, r.fetch_p95, r.score_p50, r.score_p95]

          [r.size, @names[r.method] | Enum.map(times, &number/1)]
        end
      ),
      "候補件数は、SQL が返して採点した文書数。索引が選んだ件数ではない。「索引を使った質問」以外は、PostgreSQL が全件走査を選んだ。",
      table(
        ["件数", "経路", "候補 p50", "候補 最大"] ++
          ["メモリ準備", "索引の構築", "索引のサイズ（KB）", "索引を使った質問"],
        for r <- rows do
          [
            r.size,
            @names[r.method],
            ratio(r.candidates_p50, r.size, " "),
            ratio(r.candidates_max, r.size, " "),
            number(r.prep_ms),
            number(r.index_ms),
            number(r.index_bytes && div(r.index_bytes, 1024)),
            if(r.index_used, do: ratio(r.index_used, r.queries), else: "—")
          ]
        end
      )
    ]
  end

  defp method_names, do: Enum.map(@methods, &@names[&1])

  defp sum(rows, key), do: rows |> Enum.map(&Map.fetch!(&1, key)) |> Enum.sum()

  defp average([], _key), do: "—"
  defp average(rows, key), do: number(sum(rows, key) / length(rows))

  defp ratio(found, total, separator \\ "/")
  defp ratio(_found, 0, _separator), do: "—"
  defp ratio(found, total, " "), do: "#{found} (#{round(found * 100 / total)}%)"
  defp ratio(found, total, _), do: "#{found}/#{total} (#{round(found * 100 / total)}%)"

  defp number(nil), do: "—"
  defp number(value) when is_integer(value), do: Integer.to_string(value)
  defp number(value) when value < 1 and value > 0, do: :erlang.float_to_binary(value, decimals: 3)
  defp number(value), do: :erlang.float_to_binary(value, decimals: 1)

  defp listing([]), do: "なし"
  defp listing(items), do: Enum.join(items, "、")

  defp join_lines([]), do: []
  defp join_lines(lines), do: [Enum.join(lines, "\n")]

  defp table(header, rows) do
    [header, Enum.map(header, fn _ -> "---" end) | rows]
    |> Enum.map_join("\n", &("| " <> Enum.join(&1, " | ") <> " |"))
  end
end
