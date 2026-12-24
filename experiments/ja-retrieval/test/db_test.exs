defmodule JaRetrieval.DBTest do
  use ExUnit.Case, async: false
  alias JaRetrieval.{DB, Fixtures, Normalizer, Tokenizer}

  @moduletag :db

  setup do
    conn = DB.connect!()
    env = DB.preflight!(conn)
    %{conn: conn, env: env, docs: Fixtures.load!("test/support/fixtures").docs}
  end

  defp rows(conn, sql, params \\ []), do: Postgrex.query!(conn, sql, params).rows

  test "版と文字設定を返す", %{env: env} do
    assert env.encoding == "UTF8"
    assert env.version =~ ~r/^\d+/
    assert is_binary(env.ctype)
  end

  test "正規化と分割の結果を投入し、2回呼んでも増えない", %{conn: conn, docs: docs} do
    blank = %{id: "T9", kind: "case", text: "、。", counterexample_of: nil}
    docs = docs ++ [blank]
    assert :ok = DB.reset!(conn, docs)
    assert :ok = DB.reset!(conn, docs)

    expected =
      docs
      |> Enum.map(&[&1.id, Normalizer.normalize(&1.text), Tokenizer.grams(&1.text)])
      |> Enum.sort()

    assert rows(conn, ~s(SELECT id, norm, grams FROM ja_retrieval_exp.docs ORDER BY id)) ==
             expected
  end

  test "1000件を超えても全件を投入する", %{conn: conn} do
    docs =
      for i <- 1..2001,
          do: %{id: "N#{i}", kind: "case", text: "文書#{i}", counterexample_of: nil}

    DB.reset!(conn, docs)
    assert rows(conn, "SELECT count(*) FROM ja_retrieval_exp.docs") == [[2001]]
  end

  test "他のスキーマの表を変更しない", %{conn: conn, docs: docs} do
    Postgrex.query!(conn, "CREATE TABLE public.keep_me (v int)", [])
    on_exit(fn -> Postgrex.query!(DB.connect!(), "DROP TABLE public.keep_me", []) end)
    Postgrex.query!(conn, "INSERT INTO public.keep_me VALUES (42)", [])
    DB.reset!(conn, docs)
    assert rows(conn, "SELECT v FROM public.keep_me") == [[42]]
  end

  test "索引を作り、時間とサイズを返す", %{conn: conn, docs: docs} do
    DB.reset!(conn, docs)
    assert %{i1: i1, i2: i2} = DB.create_indexes!(conn)
    for i <- [i1, i2], do: assert(i.ms > 0 and i.bytes > 0)

    names =
      rows(conn, "SELECT indexname FROM pg_indexes WHERE schemaname = 'ja_retrieval_exp'")

    assert Enum.sort(names) == [["docs_grams_i1"], ["docs_norm_i2"], ["docs_pkey"]]
  end

  test "ロケールが C のDBを拒否する", %{conn: conn} do
    Postgrex.query!(
      conn,
      "CREATE DATABASE jr_locale_c TEMPLATE template0 LOCALE 'C' ENCODING 'UTF8'",
      []
    )

    on_exit(fn -> Postgrex.query!(DB.connect!(), "DROP DATABASE jr_locale_c", []) end)
    other = DB.connect!(database: "jr_locale_c")
    assert_raise RuntimeError, ~r/show_trgm/, fn -> DB.preflight!(other) end
    GenServer.stop(other)
  end
end
