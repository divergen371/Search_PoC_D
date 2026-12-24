defmodule JaRetrieval.Evaluation do
  @moduledoc "質問ごとに、1回検索（`:single`）と再検索あり（`:requery`）を採点する。"

  alias JaRetrieval.{Metrics, Ranking}

  @methods [:s1, :s2, :s3]
  @depth 10

  @type row :: map
  @type search_fun :: (atom, String.t() -> [Ranking.scored()])

  @spec run([JaRetrieval.Fixtures.query()], search_fun, [JaRetrieval.Fixtures.doc()]) ::
          {[row], %{atom => String.t()}}
  def run(queries, search_fun, docs) do
    by_id = Map.new(docs, &{&1.id, &1})

    Enum.reduce(@methods, {[], %{}}, fn method, {rows, failures} ->
      try do
        {rows ++ Enum.flat_map(queries, &rows(&1, method, search_fun, by_id)), failures}
      rescue
        error -> {rows, Map.put(failures, method, Exception.message(error))}
      end
    end)
  end

  defp rows(query, method, search_fun, by_id) do
    first = search_fun.(method, query.query)
    others = Enum.map(query.reformulations, &search_fun.(method, &1))

    [
      row(query, method, :single, first, by_id),
      row(query, method, :requery, Ranking.rrf([first | others]), by_id)
    ]
  end

  defp row(query, method, mode, results, by_id) do
    top10 = results |> Enum.take(@depth) |> Enum.map(&elem(&1, 0))
    counterexamples = Enum.filter(query.required, &by_id[&1].counterexample_of)
    {found5, total} = Metrics.recall(top10, query.required, 5)
    {found10, ^total} = Metrics.recall(top10, query.required, 10)
    {counter_found, counter_total} = Metrics.recall(top10, counterexamples, 10)

    %{
      query_id: query.id,
      category: query.category,
      method: method,
      mode: mode,
      top10: top10,
      hits: Enum.filter(query.required, &(&1 in top10)),
      missed: query.required -- top10,
      found5: found5,
      found10: found10,
      total: total,
      counter_found: counter_found,
      counter_total: counter_total,
      returned: length(top10),
      chars: top10 |> Enum.map(&String.length(by_id[&1].text)) |> Enum.sum()
    }
  end
end
