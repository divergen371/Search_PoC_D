defmodule JaRetrieval.SearchTest do
  use ExUnit.Case, async: false
  alias JaRetrieval.{Corpus, DB, Fidelity, Search}

  @moduletag :db

  @docs [
    {"D1", "複数の設定更新が競合したため、所有権を分離した。"},
    {"D2", "取込の途中で SQLITE_BUSY が発生した。"},
    {"D3", "sqlitexbusy という別の名前の道具を使った。"},
    {"D4", "進捗は 100%_完了 と表示された。"},
    {"D5", "どのように進めるかを決めた。"}
  ]

  defp corpus(docs) do
    docs = for {id, text} <- docs, do: %{id: id, kind: "case", text: text, counterexample_of: nil}
    conn = DB.connect!()
    DB.preflight!(conn)
    DB.reset!(conn, docs)
    DB.create_indexes!(conn)
    Corpus.build(docs, conn)
  end

  defp ids(corpus, method, query),
    do: corpus |> Search.run(method, query) |> Map.fetch!(:results) |> Enum.map(&elem(&1, 0))

  describe "小さな例" do
    setup do: %{corpus: corpus(@docs)}

    test "標準の全文検索が落とす語を、部分一致と2文字検索は見つける", %{corpus: c} do
      assert ids(c, :s3, "所有権") == []
      assert "D1" in ids(c, :s1, "所有権") and "D1" in ids(c, :s2, "所有権")
    end

    test "全文検索は、空白で区切られた識別子なら見つける", %{corpus: c} do
      assert ids(c, :s3, "SQLITE_BUSYと所有権") == ["D2"]
    end

    test "ひらがなだけの質問", %{corpus: c} do
      for m <- [:s1, :s1_index, :s3], do: assert(ids(c, m, "どうやるの") == [])
      assert ids(c, :s2, "どのように") == ["D5"]

      assert Search.run(c, :s2_index, "どのように").results ==
               Search.run(c, :s2, "どのように").results
    end

    test "空や記号だけの質問は0件を返す", %{corpus: c} do
      for m <- [:s1, :s1_index, :s2, :s2_index, :s3],
          q <- ["", "？！%"],
          do: assert(ids(c, m, q) == [])
    end

    test "アンダースコアを任意の1文字として扱わない", %{corpus: c} do
      scores = Map.new(Search.run(c, :s1_index, "SQLITE_BUSY").results)
      assert scores["D2"] == 3
      assert scores["D3"] == 2
    end

    test "候補件数と時間を返す", %{corpus: c} do
      assert %{candidates: 5, fetch_ms: +0.0, score_ms: score} = Search.run(c, :s2, "所有権")
      assert score > 0
      assert %{candidates: 1, fetch_ms: fetch} = Search.run(c, :s2_index, "所有権")
      assert fetch > 0
    end
  end

  @pieces ~w(設計 記憶 する した の が 索引 サーバー ﾃﾞｰﾀ SQLITE_BUSY sqlite x_y a % _ \\ ' 、 。) ++
            [" ", "型"]

  defp random_text(max),
    do: Enum.map_join(1..:rand.uniform(max), fn _ -> Enum.random(@pieces) end)

  test "索引ありは、総当たりと順位とスコアまで一致する" do
    :rand.seed(:exsss, {20_261_224, 0, 0})

    docs =
      for i <- 1..300 do
        common = if rem(i, 10) == 0, do: "", else: "する"
        {"R#{i}", random_text(25) <> "。" <> common}
      end

    queries = ["する", "型", "設計する"] ++ for(_ <- 1..100, do: random_text(4))
    c = corpus(docs)

    check = fn corpus ->
      for query <- queries, {exact, indexed} <- [s1: :s1_index, s2: :s2_index] do
        assert Fidelity.compare(
                 Search.run(corpus, exact, query).results,
                 Search.run(corpus, indexed, query).results
               ) == :ok,
               "#{indexed} が一致しない: #{inspect(query)}"
      end
    end

    check.(c)

    {:ok, _} =
      Postgrex.transaction(c.conn, fn tx ->
        DB.query!(tx, "SET LOCAL enable_seqscan = off")

        for {method, index} <- [s1_index: "docs_norm_i2", s2_index: "docs_grams_i1"] do
          {sql, params} = Search.sql(method, "設計する")

          plan =
            DB.query!(tx, "EXPLAIN " <> sql, params).rows |> List.flatten() |> Enum.join("\n")

          assert plan =~ index
        end

        check.(%{c | conn: tx})
      end)
  end
end
