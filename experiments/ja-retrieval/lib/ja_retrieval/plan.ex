defmodule JaRetrieval.Plan do
  @moduledoc "PostgreSQL が実際に選んだ実行計画。索引を使ったかどうかと、DB内の実行時間を調べる。"

  alias JaRetrieval.{DB, Search}

  @type t :: %{ms: float, indexes: [String.t()], index_candidates: non_neg_integer | nil}

  @doc """
  検索の SQL を `EXPLAIN (ANALYZE)` で実行する。SQL を実行しない場合は `nil`。

  `index_candidates` は、本文と照合する前に索引が選んだ件数。索引を使わなければ `nil`。
  """
  @spec run(Postgrex.conn(), Search.method(), String.t()) :: t | nil
  def run(conn, method, query) do
    with {sql, params} <- Search.sql(method, query) do
      plan =
        conn
        |> DB.query!("EXPLAIN (ANALYZE, FORMAT TEXT) " <> sql, params)
        |> Map.fetch!(:rows)
        |> Enum.join("\n")

      [_, ms] = Regex.run(~r/Execution Time: ([\d.]+) ms/, plan)

      # PostgreSQL 18 では rows が小数で出る。
      scans = Regex.scan(~r/Index Scan on (\S+).*?actual time=\S+ rows=(\d+)/, plan)

      %{
        ms: String.to_float(ms),
        indexes: Enum.map(scans, fn [_, name, _] -> name end),
        index_candidates:
          scans
          |> Enum.map(fn [_, _, rows] -> String.to_integer(rows) end)
          |> Enum.max(fn -> nil end)
      }
    end
  end

  @doc "質問のうち、索引を使ったものの数。"
  @spec index_used(Postgrex.conn(), Search.method(), [String.t()]) :: non_neg_integer
  def index_used(conn, method, queries),
    do: Enum.count(queries, &used?(run(conn, method, &1)))

  @spec used?(t | nil) :: boolean
  def used?(plan), do: plan != nil and plan.indexes != []

  @doc "全件走査を禁じて `fun` を実行する。`fun` には、その設定が有効な接続を渡す。"
  @spec force_index(Postgrex.conn(), (Postgrex.conn() -> result)) :: result when result: var
  def force_index(conn, fun) do
    {:ok, result} =
      Postgrex.transaction(
        conn,
        fn tx ->
          DB.query!(tx, "SET LOCAL enable_seqscan = off")
          fun.(tx)
        end,
        timeout: :infinity
      )

    result
  end
end
