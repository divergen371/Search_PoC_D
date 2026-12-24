defmodule JaRetrieval.Search do
  @moduledoc """
  5つの検索経路。`:s1` と `:s2` はメモリ上の総当たりで、索引ありの結果を照合する基準になる。
  """

  alias JaRetrieval.{BM25, Corpus, DB, Ranking, Tokenizer}

  @type method :: :s1 | :s1_index | :s2 | :s2_index | :s3
  @type outcome :: %{
          results: [Ranking.scored()],
          fetch_ms: float,
          score_ms: float,
          candidates: non_neg_integer
        }

  @spec run(Corpus.t(), method, String.t()) :: outcome
  def run(%Corpus{} = corpus, method, query) do
    {rows, fetch_ms} = timed(fn -> fetch(corpus, method, query) end)
    {results, score_ms} = timed(fn -> rows |> score(corpus, method, query) |> Ranking.sort() end)

    %{
      results: results,
      fetch_ms: if(method in [:s1, :s2], do: 0.0, else: fetch_ms),
      score_ms: score_ms,
      candidates: length(rows)
    }
  end

  @doc "索引ありの経路と全文検索で実行する SQL。メモリ上の方式と、語が取れない場合は `nil`。"
  @spec sql(method, String.t()) :: {String.t(), list} | nil
  def sql(:s1_index, query) do
    with [_ | _] = terms <- Tokenizer.terms(query) do
      {"""
       SELECT id, (SELECT count(*) FROM unnest($1::text[]) AS p WHERE norm LIKE p)
       FROM ja_retrieval_exp.docs
       WHERE norm LIKE ANY ($1::text[])
       """, [Enum.map(terms, &("%" <> escape_like(&1) <> "%"))]}
    else
      [] -> nil
    end
  end

  def sql(:s2_index, query) do
    case query |> Tokenizer.grams() |> Enum.uniq() do
      [] -> nil
      grams -> {"SELECT id, grams FROM ja_retrieval_exp.docs WHERE grams && $1::text[]", [grams]}
    end
  end

  def sql(:s3, query) do
    case Tokenizer.terms(query) do
      [] ->
        nil

      terms ->
        tsquery = Enum.map_join(1..length(terms), " || ", &"plainto_tsquery('simple', $#{&1})")

        {"""
         SELECT id, ts_rank_cd(tsv, q)
         FROM ja_retrieval_exp.docs, (SELECT #{tsquery} AS q) AS s
         WHERE tsv @@ q
         """, terms}
    end
  end

  def sql(method, _query) when method in [:s1, :s2], do: nil

  defp fetch(corpus, method, _query) when method in [:s1, :s2], do: corpus.docs

  defp fetch(corpus, method, query) do
    case sql(method, query) do
      nil -> []
      {sql, params} -> DB.query!(corpus.conn, sql, params).rows
    end
  end

  defp score(entries, _corpus, :s1, query) do
    terms = Tokenizer.terms(query)
    for doc <- entries, do: {doc.id, Enum.count(terms, &String.contains?(doc.norm, &1))}
  end

  defp score(entries, corpus, :s2, query) do
    grams = Tokenizer.grams(query)
    for doc <- entries, do: {doc.id, BM25.score(corpus.stats, doc.tf, doc.len, grams)}
  end

  defp score(rows, corpus, :s2_index, query) do
    grams = Tokenizer.grams(query)

    for [id, doc_grams] <- rows do
      {id, BM25.score(corpus.stats, Enum.frequencies(doc_grams), length(doc_grams), grams)}
    end
  end

  defp score(rows, _corpus, method, _query) when method in [:s1_index, :s3],
    do: Enum.map(rows, &List.to_tuple/1)

  defp escape_like(term), do: String.replace(term, ["\\", "%", "_"], &("\\" <> &1))

  defp timed(fun) do
    started = System.monotonic_time()
    result = fun.()
    elapsed = System.convert_time_unit(System.monotonic_time() - started, :native, :nanosecond)
    {result, elapsed / 1_000_000}
  end
end
