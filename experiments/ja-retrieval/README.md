# 日本語検索実験

埋め込みなしの3つの検索方式を、同じ日本語データで比べる実験です。結果は Veteran の TASK-11（ハイブリッド検索）の判断材料にします。

- [設計書](DESIGN.md) / [実装計画](PLAN.md) / [データのレビュー表](fixtures/README.md) / [測定結果と推奨](RESULTS.md)

| 方式 | 内容 |
|---|---|
| S1 | 語の部分一致。索引ありでは `pg_trgm` を使う |
| S2 | 2文字単位の BM25。索引ありでは GIN 索引で候補を選ぶ |
| S3 | PostgreSQL 標準の全文検索（`simple`） |

## 準備

- Elixir 1.20 以降と、対応する Erlang/OTP
- PostgreSQL 16 以降（`pg_trgm` を含むもの）

```bash
mix deps.get
```

## テスト

```bash
mix test                                    # DBを使わないテスト
scripts/with_db.sh mix test --include db    # すべてのテスト
```

`scripts/with_db.sh` は使い捨てのDBを起動し、終了時に削除します。別の版を使うときは `PG_BIN` を指定します。

## 測定

```bash
mix ja.fixtures check                       # データの検査
mix ja.fixtures freeze                      # レビュー後に凍結
scripts/with_db.sh mix ja.run               # 測定して reports/ に出力
scripts/with_db.sh mix run --no-start scripts/index_check.exs   # 索引の使われ方を調べる（約5分）
```

凍結していないデータや、凍結後に変更したデータでは測定できません。オプションは `mix help ja.run` で確認できます。

## 既存のDBにつなぐ場合

`JR_PG_HOST`（または `JR_PG_SOCKET_DIR`）、`JR_PG_PORT`、`JR_PG_DATABASE`、`JR_PG_USER`、`JR_PG_PASSWORD` を設定し、`scripts/with_db.sh` を使わずに実行します。スキーマ `ja_retrieval_exp` は毎回**削除して作り直します**。また、拡張 `pg_trgm` がなければ追加します。それ以外は変更しません。
