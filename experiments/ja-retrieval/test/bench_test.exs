defmodule JaRetrieval.BenchTest do
  use ExUnit.Case, async: false
  alias JaRetrieval.{Bench, Corpus, DB, Fixtures, Synth}

  setup_all do: %{docs: Fixtures.load!("test/support/fixtures").docs}

  test "最近順位法のパーセンタイル" do
    assert Bench.percentile(Enum.to_list(1..100), 95) == 95
    assert Bench.percentile(Enum.to_list(100..1//-1), 50) == 50
    assert Bench.percentile([3], 95) == 3
    assert Bench.percentile([1, 2], 50) == 1
  end

  test "同じシードなら同じ文書を、指定件数だけ作る", %{docs: docs} do
    made = Synth.docs(docs, 500)
    assert made == Synth.docs(docs, 500)
    assert made != Synth.docs(docs, 500, {1, 2, 3})
    assert length(made) == 500
    assert made |> Enum.map(& &1.id) |> Enum.uniq() |> length() == 500

    for doc <- made do
      count = doc.text |> String.graphemes() |> Enum.count(&(&1 == "。"))
      assert count in 2..4
    end
  end

  test "計測するプロセスのヒープに全文書を載せない", %{docs: docs} do
    corpus = docs |> Synth.docs(2000) |> Corpus.build(nil)
    words = :erts_debug.flat_size(corpus)

    {same?, heap} =
      Bench.with_shared(corpus, fn shared ->
        :erlang.garbage_collect()
        {:total_heap_size, heap} = Process.info(self(), :total_heap_size)
        {shared.stats.n == 2000, heap}
      end)

    assert same?
    assert heap < words / 10
  end

  @tag :db
  test "4経路の内訳と候補件数を返す", %{docs: docs} do
    conn = DB.connect!()
    DB.preflight!(conn)
    assert {:ok, rows} = Bench.run(conn, docs, ["設定", "SQLITE_BUSY", "どうやるの"], [50, 80])

    assert for(r <- rows, do: {r.size, r.method}) ==
             for(s <- [50, 80], m <- [:s1, :s1_index, :s2, :s2_index], do: {s, m})

    for r <- rows do
      assert r.p95 >= r.p50 and r.p50 > 0
      assert r.candidates_max <= r.size
      assert r.prep_ms > 0
    end

    exact = Enum.find(rows, &(&1.method == :s2))
    assert %{db_ms_p50: nil, index_ms: nil, index_bytes: nil, index_used: nil} = exact
    assert exact.candidates_p50 == 50

    indexed = Enum.find(rows, &(&1.method == :s2_index))
    assert indexed.db_ms_p95 > 0 and indexed.fetch_p50 > 0 and indexed.index_bytes > 0
    assert indexed.queries == 3 and indexed.index_used in 0..3
  end
end
