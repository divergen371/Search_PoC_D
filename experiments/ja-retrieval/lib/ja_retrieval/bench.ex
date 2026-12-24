defmodule JaRetrieval.Bench do
  @moduledoc "文書数を変えて、総当たりと索引ありの速度を内訳付きで測る。"

  alias JaRetrieval.{Corpus, DB, Fidelity, Search, Synth}

  @methods [:s1, :s1_index, :s2, :s2_index]
  @rounds 5

  @doc "最近順位法。"
  @spec percentile([number], 1..100) :: number
  def percentile(values, p) do
    values |> Enum.sort() |> Enum.at(ceil(p * length(values) / 100) - 1)
  end

  @spec run(pid, [JaRetrieval.Fixtures.doc()], [String.t()], [pos_integer]) ::
          {:ok, [map]} | {:fidelity_failed, map}
  def run(conn, source, queries, sizes) do
    Enum.reduce_while(sizes, {:ok, []}, fn size, {:ok, rows} ->
      case run_size(conn, source, queries, size) do
        {:ok, new} -> {:cont, {:ok, rows ++ new}}
        failed -> {:halt, failed}
      end
    end)
  end

  defp run_size(conn, source, queries, size) do
    docs = Synth.docs(source, size)
    :ok = DB.reset!(conn, docs)
    indexes = DB.create_indexes!(conn)

    started = System.monotonic_time()
    corpus = Corpus.build(docs, conn)
    prep_us = System.convert_time_unit(System.monotonic_time() - started, :native, :microsecond)

    with_shared(corpus, fn corpus ->
      # 最初の1周は計測に含めず、忠実度の照合を兼ねる。
      fidelity = Fidelity.check(&Search.run(corpus, &1, &2).results, queries)

      if Fidelity.passed?(fidelity) do
        {:ok, Enum.map(@methods, &measure(corpus, &1, queries, size, indexes, prep_us / 1000))}
      else
        {:fidelity_failed, fidelity}
      end
    end)
  end

  @doc """
  文書を共有領域（`:persistent_term`）に置き、別プロセスで `fun` を実行する。

  計測するプロセスのヒープに全文書があると、ごみ回収がそれを毎回走査し、
  検索の時間が何倍にも伸びて見える。
  """
  @spec with_shared(Corpus.t(), (Corpus.t() -> result)) :: result when result: var
  def with_shared(corpus, fun) do
    key = {__MODULE__, make_ref()}
    :persistent_term.put(key, corpus)

    try do
      fn -> fun.(:persistent_term.get(key)) end |> Task.async() |> Task.await(:infinity)
    after
      :persistent_term.erase(key)
    end
  end

  defp measure(corpus, method, queries, size, indexes, prep_ms) do
    samples =
      for _ <- 1..@rounds, query <- queries do
        # 前の検索のごみ回収が、次の計測に入らないようにする。
        :erlang.garbage_collect()
        corpus |> Search.run(method, query) |> Map.delete(:results)
      end

    totals = Enum.map(samples, &(&1.fetch_ms + &1.score_ms))
    explained = Enum.map(queries, &explain(corpus.conn, method, &1))
    db_ms = explained |> Enum.map(& &1.ms) |> Enum.reject(&is_nil/1)
    index = index_of(method, indexes)

    %{
      size: size,
      method: method,
      p50: percentile(totals, 50),
      p95: percentile(totals, 95),
      db_ms_p50: percentile_or_nil(db_ms, 50),
      db_ms_p95: percentile_or_nil(db_ms, 95),
      fetch_p50: samples |> Enum.map(& &1.fetch_ms) |> percentile(50),
      fetch_p95: samples |> Enum.map(& &1.fetch_ms) |> percentile(95),
      score_p50: samples |> Enum.map(& &1.score_ms) |> percentile(50),
      score_p95: samples |> Enum.map(& &1.score_ms) |> percentile(95),
      candidates_p50: samples |> Enum.map(& &1.candidates) |> percentile(50),
      candidates_max: samples |> Enum.map(& &1.candidates) |> Enum.max(),
      recheck_removed_max: explained |> Enum.map(& &1.removed) |> Enum.max(),
      prep_ms: prep_ms,
      index_ms: index && index.ms,
      index_bytes: index && index.bytes,
      plans: explained |> Enum.flat_map(& &1.indexes) |> Enum.uniq() |> Enum.sort()
    }
  end

  defp index_of(:s1_index, indexes), do: indexes.i2
  defp index_of(:s2_index, indexes), do: indexes.i1
  defp index_of(_method, _indexes), do: nil

  defp percentile_or_nil([], _p), do: nil
  defp percentile_or_nil(values, p), do: percentile(values, p)

  defp explain(conn, method, query) do
    case Search.sql(method, query) do
      nil ->
        %{ms: nil, removed: 0, indexes: []}

      {sql, params} ->
        plan =
          conn
          |> DB.query!("EXPLAIN (ANALYZE, FORMAT TEXT) " <> sql, params)
          |> Map.fetch!(:rows)
          |> Enum.join("\n")

        [_, ms] = Regex.run(~r/Execution Time: ([\d.]+) ms/, plan)

        removed =
          case Regex.run(~r/Rows Removed by Index Recheck: (\d+)/, plan) do
            [_, count] -> String.to_integer(count)
            nil -> 0
          end

        indexes = ~r/Index Scan on (\S+)/ |> Regex.scan(plan) |> Enum.map(&List.last/1)
        %{ms: String.to_float(ms), removed: removed, indexes: indexes}
    end
  end
end
