# 索引が実際に使われているかと、取得時間へのごみ回収の影響を調べる補足測定。
# 使い方: scripts/with_db.sh mix run --no-start scripts/index_check.exs > results/index-check-pg16.md
alias JaRetrieval.{Bench, DB, Fixtures, Plan, Search, Synth}

{:ok, _} = Application.ensure_all_started(:postgrex)
data = Fixtures.load!("fixtures")
true = Fixtures.frozen?("fixtures")
queries = for q <- data.queries, q.split == "final", do: q.query
conn = DB.connect!()
db = DB.preflight!(conn)

set = fn setting, fun ->
  {:ok, result} =
    Postgrex.transaction(
      conn,
      fn tx ->
        if setting, do: DB.query!(tx, "SET LOCAL #{setting} = off")
        fun.(tx)
      end,
      timeout: :infinity
    )

  result
end

p = fn values, percent -> values |> Bench.percentile(percent) |> Float.round(1) end
row = fn cells -> IO.puts("| " <> Enum.join(cells, " | ") <> " |") end
sizes = [1_000, 10_000, 100_000]

IO.puts("# 索引の使われ方の補足測定\n")
IO.puts("PostgreSQL #{db.version}。最終用の質問#{length(queries)}件を、設定ごとに2周した2周目の値。\n")
IO.puts("## 実行計画とDB内の時間（ミリ秒）\n")
IO.puts("「索引が選んだ件数」は、本文と照合する前の件数で、索引を使った質問だけの値。S1 は語ごとの件数の合計なので、文書数を超えることがある。\n")

row.(~w(件数 方式 計画 索引を使った質問 DB内p50 DB内p95 索引が選んだ件数p50 同最大))
row.(List.duplicate("---", 8))

for size <- sizes do
  DB.reset!(conn, Synth.docs(data.docs, size))
  DB.create_indexes!(conn)

  for {method, name} <- [s1_index: "S1", s2_index: "S2"],
      {setting, label} <- [
        {nil, "既定"},
        {"enable_bitmapscan", "全件走査のみ"},
        {"enable_seqscan", "索引を強制"}
      ] do
    plans =
      set.(setting, fn tx ->
        for _ <- 1..2 do
          for q <- queries, plan = Plan.run(tx, method, q), do: plan
        end
        |> List.last()
      end)

    ms = Enum.map(plans, & &1.ms)
    selected = for %{index_candidates: n} when n != nil <- plans, do: n

    counts =
      if selected == [],
        do: ["—", "—"],
        else: [Bench.percentile(selected, 50), Enum.max(selected)]

    row.(
      [size, name, label, "#{length(selected)}/#{length(plans)}", p.(ms, 50), p.(ms, 95)] ++
        counts
    )
  end
end

IO.puts("\n## S2（索引あり）の取得時間と、Elixir の初期ヒープ（10万件、ミリ秒）\n")
IO.puts("初期ヒープを大きくすると、取得中のごみ回収が減る。各質問を1回ずつ、別プロセスで実行した。\n")
row.(["初期ヒープ", "取得 p50", "取得 p95", "取得 最大"])
row.(List.duplicate("---", 4))

for {label, words} <- [{"既定", 233}, {"約1.6GB", 200_000_000}] do
  times =
    for q <- queries, {sql, params} <- List.wrap(Search.sql(:s2_index, q)) do
      parent = self()

      :erlang.spawn_opt(
        fn ->
          {us, _} = :timer.tc(fn -> DB.query!(conn, sql, params) end)
          send(parent, {:time, us / 1000})
        end,
        [:link, min_heap_size: words]
      )

      receive do: ({:time, ms} -> ms)
    end

  row.([label, p.(times, 50), p.(times, 95), Float.round(Enum.max(times), 1)])
end
