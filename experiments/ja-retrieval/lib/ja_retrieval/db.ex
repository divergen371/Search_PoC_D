defmodule JaRetrieval.DB do
  @moduledoc """
  接続、事前確認、表と索引の作成。

  作るものはスキーマ `ja_retrieval_exp` の中だけに置き、他のスキーマには触れない。
  """

  alias JaRetrieval.{Normalizer, Tokenizer}

  @batch 1000
  # 分割結果は記号や制御文字を含まないため、区切りに使える。
  @separator "\x1F"

  @spec connect!(keyword) :: pid
  def connect!(overrides \\ []) do
    {:ok, conn} =
      env_options() |> Keyword.merge(overrides) |> Postgrex.start_link()

    conn
  end

  defp env_options do
    address =
      case System.get_env("JR_PG_SOCKET_DIR") do
        nil -> [hostname: System.get_env("JR_PG_HOST") || raise(missing_env())]
        dir -> [socket_dir: dir]
      end

    address ++
      [
        port: "JR_PG_PORT" |> System.get_env("5432") |> String.to_integer(),
        database: System.get_env("JR_PG_DATABASE", "postgres"),
        username: System.get_env("JR_PG_USER", "postgres"),
        password: System.get_env("JR_PG_PASSWORD"),
        pool_size: 1,
        timeout: :infinity
      ]
  end

  defp missing_env,
    do: "JR_PG_SOCKET_DIR か JR_PG_HOST を設定するか、scripts/with_db.sh から実行してください"

  @doc "日本語を扱えるDBかを確かめる。`pg_trgm` もここで用意する。"
  @spec preflight!(pid) :: %{version: String.t(), encoding: String.t(), ctype: String.t()}
  def preflight!(conn) do
    query!(conn, "CREATE EXTENSION IF NOT EXISTS pg_trgm")

    [[version, encoding, ctype]] =
      query!(conn, """
      SELECT current_setting('server_version'), current_setting('server_encoding'),
             datctype::text
      FROM pg_database WHERE datname = current_database()
      """).rows

    if encoding != "UTF8", do: raise("DBの文字コードが UTF8 ではありません: #{encoding}")

    if query!(conn, "SELECT cardinality(show_trgm('記憶'))").rows == [[0]],
      do: raise("show_trgm('記憶') が空です。日本語を扱えないロケールです: #{ctype}")

    %{version: version, encoding: encoding, ctype: ctype}
  end

  @doc "表を作り直して文書を投入する。索引は作らない。"
  @spec reset!(pid, [JaRetrieval.Fixtures.doc()]) :: :ok
  def reset!(conn, docs) do
    {:ok, :ok} =
      Postgrex.transaction(
        conn,
        fn tx ->
          query!(tx, "SET LOCAL client_min_messages = warning")
          query!(tx, "DROP SCHEMA IF EXISTS ja_retrieval_exp CASCADE")
          query!(tx, "CREATE SCHEMA ja_retrieval_exp")

          query!(tx, """
          CREATE TABLE ja_retrieval_exp.docs (
            id text PRIMARY KEY,
            norm text NOT NULL,
            grams text[] NOT NULL,
            tsv tsvector NOT NULL
          )
          """)

          docs |> Enum.chunk_every(@batch) |> Enum.each(&insert!(tx, &1))
        end,
        timeout: :infinity
      )

    query!(conn, "ANALYZE ja_retrieval_exp.docs")
    :ok
  end

  defp insert!(conn, docs) do
    query!(
      conn,
      """
      INSERT INTO ja_retrieval_exp.docs (id, norm, grams, tsv)
      SELECT id, norm, string_to_array(grams, $4), to_tsvector('simple', norm)
      FROM unnest($1::text[], $2::text[], $3::text[]) AS t(id, norm, grams)
      """,
      [
        Enum.map(docs, & &1.id),
        Enum.map(docs, &Normalizer.normalize(&1.text)),
        Enum.map(docs, &(&1.text |> Tokenizer.grams() |> Enum.join(@separator))),
        @separator
      ]
    )
  end

  @spec create_indexes!(pid) :: %{
          i1: %{ms: float, bytes: integer},
          i2: %{ms: float, bytes: integer}
        }
  def create_indexes!(conn) do
    sizes = %{
      i1: create_index!(conn, "docs_grams_i1", "grams"),
      i2: create_index!(conn, "docs_norm_i2", "norm gin_trgm_ops")
    }

    query!(conn, "ANALYZE ja_retrieval_exp.docs")
    sizes
  end

  defp create_index!(conn, name, column) do
    started = System.monotonic_time()
    query!(conn, "CREATE INDEX #{name} ON ja_retrieval_exp.docs USING gin (#{column})")
    elapsed = System.convert_time_unit(System.monotonic_time() - started, :native, :microsecond)
    [[bytes]] = query!(conn, "SELECT pg_relation_size('ja_retrieval_exp.#{name}')").rows
    %{ms: elapsed / 1000, bytes: bytes}
  end

  @doc "時間切れを設けずに実行する。"
  @spec query!(Postgrex.conn(), String.t(), list) :: Postgrex.Result.t()
  def query!(conn, sql, params \\ []),
    do: Postgrex.query!(conn, sql, params, timeout: :infinity)
end
