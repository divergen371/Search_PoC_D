# 日本語検索実験 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 埋め込みなしの3つの検索方式を同じ日本語データで比べ、Veteran の TASK-11 に渡す推奨を根拠付きで出す。

**Architecture:** 正規化・分割・採点・評価は純粋な Elixir 関数とし、PostgreSQL は全文検索と索引だけに使う。総当たりは Elixir のメモリ上で実行して基準とし、索引ありの結果をそれと照合する。

**Tech Stack:** Elixir 1.20、Postgrex、PostgreSQL 16（最後に18でも確認）、`pg_trgm`、ExUnit

**Spec:** `experiments/ja-retrieval/DESIGN.md`

## Global Constraints

- 作業場所は `experiments/ja-retrieval/` だけ。D言語のコードと Veteran リポジトリは変更しない。以下のパスとコマンドは、すべてこのディレクトリを基準とする。
- Elixir は `~> 1.20`。直接の外部依存は `{:postgrex, "~> 0.19"}` のみ。JSON は標準の `JSON` モジュールを使う。
- 名前空間は `JaRetrieval`、アプリ名は `:ja_retrieval`。
- 結果は常に `[{id :: String.t(), score :: number}]`。スコア降順、同点は文書IDのバイト順で昇順。スコア0は含めない。
- BM25 は `k1=1.2`、`b=0.75`。RRF は `k=60`、順位は1から数える。
- 実験で作る表と索引は、スキーマ `ja_retrieval_exp` の中だけに置く。
- データはすべて架空とする。
- **データの凍結前に、本番用 `fixtures/` に対して検索を実行しない。** 開発中のテストは `test/support/fixtures/` を使う。
- DBが必要なテストには `@moduletag :db` を付け、通常の `mix test` では除外する。

## Review Focus

1. ひらがなだけの質問（「どうやるの」）: S1 と S3 は0件を返し、エラーにならない。S2 は検索できる。→ Task 6
2. `SQLITE_BUSY` の `_` が `LIKE` の任意1文字として働き、`sqlitexbusy` に一致する: 一致してはいけない。→ Task 6
3. 「する」のように大半の文書に含まれる語: 索引を使っても使わなくても、総当たりと一致する。→ Task 6
4. 半角カナ（`ｻｰﾊﾞｰ`）や、濁点が分離した文字（macOS のファイル名など）: 通常の表記と同じ語として扱う。→ Task 1
5. 接続先を誤って既存のDBにした場合: 他のスキーマの表を変更・削除しない。→ Task 5

## ファイル構成

| ファイル | 責務 |
|---|---|
| `lib/ja_retrieval/normalizer.ex` / `tokenizer.ex` | 正規化 / 2文字と語への分割 |
| `lib/ja_retrieval/ranking.ex` | 並べ替えと RRF |
| `lib/ja_retrieval/bm25.ex` | 統計と採点 |
| `lib/ja_retrieval/fixtures.ex` | 読み込み、検査、凍結の確認 |
| `lib/ja_retrieval/db.ex` | 接続、事前確認、表と索引の作成 |
| `lib/ja_retrieval/corpus.ex` / `search.ex` | 検索用データの準備 / 5つの検索経路 |
| `lib/ja_retrieval/fidelity.ex` / `metrics.ex` / `evaluation.ex` | 索引の照合 / 指標 / 質問ごとの評価 |
| `lib/ja_retrieval/synth.ex` / `bench.ex` | 速度測定用の文書 / 計測 |
| `lib/ja_retrieval/report.ex` | Markdown の出力 |
| `lib/mix/tasks/ja.fixtures.ex` / `ja.run.ex` | コマンド |
| `scripts/with_db.sh` | 使い捨てDBの起動と後始末 |

## 事前準備

Elixir 1.20 と対応する Erlang/OTP を導入し、`elixir --version` で確認する。この環境では `repo.hex.pm` と `builds.hex.pm` の許可が必要。

---

### Task 1: プロジェクト作成、正規化、分割

**Files:**
- Create: `mix.exs`、`.formatter.exs`、`.gitignore`（`_build/`、`deps/`、`reports/`）、`lib/ja_retrieval/normalizer.ex`、`lib/ja_retrieval/tokenizer.ex`
- Test: `test/test_helper.exs`（`ExUnit.start(exclude: [:db])`）、`test/tokenizer_test.exs`

**Interfaces — Produces:**
- `Normalizer.normalize(String.t()) :: String.t()` — NFKC の後に小文字化
- `Tokenizer.grams(String.t()) :: [String.t()]` — 重複を残し、出現順。入力は内部で正規化する
- `Tokenizer.terms(String.t()) :: [String.t()]` — 重複なし、出現順。入力は内部で正規化する

- [ ] **Step 1: 失敗するテストを書く**

```elixir
test "2文字への分割" do
  assert grams("設計のA_b") == ["設計", "計の", "a_b", "a", "b"]
  assert grams("設計設計") == ["設計", "計設", "設計"]
  assert grams("型") == ["型"]
  assert grams("A型B") == ["a", "型", "b"]
  assert grams("、。!?") == [] and grams("") == []
end

test "語への分割" do
  assert terms("ＳＱＬＩＴＥ_BUSYで所有権が競合") ==
           ["sqlite_busy", "sqlite", "busy", "所有権", "競合"]
  assert terms("設定ファイルの更新、更新") == ["設定", "ファイル", "更新"]
  assert terms("人々のサーバー") == ["人々", "サーバー"]
  assert terms("どうやるの") == []
  assert terms("型とは何か") == []
  assert terms(" 型 ") == ["型"]
end

test "表記の統一" do
  assert terms("ｻｰﾊﾞｰ") == ["サーバー"]
  assert terms("サーハ\u3099ー") == ["サーバー"]
  refute terms("サーバ") == terms("サーバー")
end
```

- [ ] **Step 2:** `mix test` — `Tokenizer` が未定義で失敗することを確認
- [ ] **Step 3: 実装する。** 正規化後に次の正規表現（`u` 付き）で切り出す。
  - 日本語の連続: `[\p{Han}\p{Hiragana}\p{Katakana}ー]+`、漢字語: `\p{Han}+`、カタカナ語: `[\p{Katakana}ー]+`、英数字: `[a-z0-9_]+`
  - `_` を含む英数字は、全体、空でない各部分の順に出す。`_` だけの文字列は捨てる
  - `terms` は2文字以上だけを残す。前後の空白を除いた質問全体が日本語または英数字の1文字なら、それを返す
- [ ] **Step 4:** `mix test` — すべて成功
- [ ] **Step 5:** コミット `feat(ja-retrieval): 正規化と分割を追加`

---

### Task 2: 順位付けと BM25

**Files:**
- Create: `lib/ja_retrieval/ranking.ex`、`lib/ja_retrieval/bm25.ex`
- Test: `test/ranking_test.exs`、`test/bm25_test.exs`

**Interfaces — Produces:**
- `Ranking.sort([{id, number}]) :: [{id, number}]` — 0を除き、共通の順序で並べる
- `Ranking.rrf([[{id, number}]], pos_integer() \\ 60) :: [{id, float}]`
- `BM25.stats([[String.t()]]) :: %BM25{n: integer, avgdl: float, df: %{String.t() => integer}}` — 引数は文書ごとの `grams`
- `BM25.score(%BM25{}, tf :: %{String.t() => integer}, len :: integer, query_grams :: [String.t()]) :: float`

- [ ] **Step 1: 失敗するテストを書く**

```elixir
test "同点は文書ID順、0は除く" do
  assert Ranking.sort([{"b", 1}, {"a", 1}, {"c", 2}, {"d", 0}]) == [{"c", 2}, {"a", 1}, {"b", 1}]
end

test "RRF" do
  [{"a", a}, {"b", b}] = Ranking.rrf([[{"a", 9}, {"b", 1}], [{"b", 5}, {"a", 1}]])
  assert_in_delta a, 1 / 61 + 1 / 62, 1.0e-12
  assert a == b
  assert Ranking.rrf([[], [{"x", 3}]]) == [{"x", 1 / 61}]
end

test "手計算と一致する" do
  s = BM25.stats([~w(ab bc), ~w(ab ab cd de)])
  assert_in_delta BM25.score(s, %{"ab" => 1, "bc" => 1}, 2, ["ab"]), 0.211109, 1.0e-6
  assert_in_delta BM25.score(s, %{"ab" => 2, "cd" => 1, "de" => 1}, 4, ["ab"]), 0.229204, 1.0e-6
  assert BM25.score(s, %{"ab" => 1}, 1, ["zz"]) == 0.0
  assert BM25.score(s, %{"ab" => 1}, 1, ["ab", "ab"]) == BM25.score(s, %{"ab" => 1}, 1, ["ab"])
end

test "文書が0件でも落ちない" do
  assert BM25.stats([]).n == 0
end
```

- [ ] **Step 2:** `mix test test/ranking_test.exs test/bm25_test.exs` — 失敗を確認
- [ ] **Step 3: 実装する。** `idf = ln(1 + (n − df + 0.5) / (df + 0.5))`。これで値が必ず正になる。質問側の重複は除き、**出現順に**足す（経路ごとの浮動小数の差を防ぐため）
- [ ] **Step 4:** 同じコマンドで成功を確認
- [ ] **Step 5:** コミット `feat(ja-retrieval): BM25とRRFを追加`

---

### Task 3: データの読み込み、検査、凍結

**Files:**
- Create: `lib/ja_retrieval/fixtures.ex`、`lib/mix/tasks/ja.fixtures.ex`、`test/support/fixtures/{corpus,queries}.jsonl`（文書8件、質問は各分類1件）
- Test: `test/fixtures_test.exs`

**Interfaces:**
- Consumes: `Tokenizer.terms/1`、`Normalizer.normalize/1`
- Produces:
  - `Fixtures.load!(dir) :: %{docs: [doc], queries: [query]}` — 構造の検査を含む
  - `doc`: `%{id, kind, text, counterexample_of}`。`query`: `%{id, category, split, query, reformulations, required, related, distractors}`。キーはアトム、`kind`・`category`・`split` の値は文字列
  - `Fixtures.check_balance(data) :: [String.t()]` — 本番データだけに求める条件の違反一覧
  - `Fixtures.digest(dir) :: String.t()`、`Fixtures.frozen?(dir) :: boolean`
  - `mix ja.fixtures check|freeze [--dir DIR]`（既定 `fixtures`）

分類の値: `short_ja`、`identifier`、`mixed`、`variant`、`typo`、`paraphrase`、`counterexample`、`no_answer`。`split` は `tune` と `final`。

- [ ] **Step 1: 失敗するテストを書く。** 一時ディレクトリに書いたファイルで次を確かめる。
  - `"duplicate id"`: 文書IDの重複で、`queries.jsonl:3` の形式のファイル名と行番号を含む `ArgumentError`
  - `"unknown document"`: `required`・`related`・`distractors`・`counterexample_of` の存在しないID
  - `"unknown category"`、`"invalid json"`、必須項目の欠落、`reformulations` が3件以上
  - `"no_answer"` の `required` は空、それ以外は1件以上
  - `"counterexample"` の `required` は、主張と、それを `counterexample_of` で指す反例の両方を含む
  - 空行は読み飛ばす。行番号は元のファイルの行と一致する
  - `freeze` の後は `frozen?` が真、本文を1文字変えると偽
- [ ] **Step 2:** `mix test test/fixtures_test.exs` — 失敗を確認
- [ ] **Step 3: 実装する。**
  - `digest` は、`corpus.jsonl` と `queries.jsonl` のバイト列をこの順に連結した SHA-256。`freeze` は構造と `check_balance` の両方に合格した場合だけ `FROZEN.sha256` へ書く
  - `check_balance` の条件: 文書200件、質問60件、分類別の件数、`no_answer` 以外は `distractors` が1件以上
  - 分類別の件数（かっこ内は `tune`）: `short_ja` 8(3)、`identifier` 8(3)、`mixed` 7(2)、`variant` 7(2)、`typo` 6(2)、`paraphrase` 10(4)、`counterexample` 7(2)、`no_answer` 7(2)
  - `paraphrase` は、`query` のどの語も、正規化した `required` の本文に含まれないこと
- [ ] **Step 4:** 同じコマンドで成功を確認
- [ ] **Step 5:** コミット `feat(ja-retrieval): データの検査と凍結を追加`

---

### Task 4: 架空データの作成とレビュー

**Files:** Create: `fixtures/corpus.jsonl`、`fixtures/queries.jsonl`、`fixtures/README.md`

**Interfaces — Consumes:** `mix ja.fixtures check`

- [ ] **Step 1: 文書200件を作る。** 内訳は `principle` 60、`case` 80、`observation` 60。1件は1〜4文、40〜250文字。IDは `D001` から。題材は共有状態の競合、DB移行、テスト、配布と失効、権限、CI、エディタとハーネスの操作に散らす。実在の人物・会社・作業履歴は使わない
- [ ] **Step 2: 質問60件を作る。** IDは `Q01` から。エージェントが作業中に実際に尋ねる文にする。言い直しは、正解の本文を写さず、質問だけから思い付く表現にする
- [ ] **Step 3:** `mix ja.fixtures check` — `OK: 200 docs, 60 queries` を確認。違反は検索を実行せずに直す
- [ ] **Step 4:** 質問ごとに、質問、正解の本文、紛らわしい文書を並べたレビュー表を `fixtures/README.md` に書き、コミットする `test(ja-retrieval): 架空データの案を追加`
- [ ] **Step 5: リポジトリオーナーにレビューを依頼する。** 確認点は、正解の過不足、質問の自然さ、紛らわしい文書が本当に不正解か。**承認まで Step 6 へ進まない。** 待つ間に Task 5〜8 を `test/support/fixtures/` で進めてよい
- [ ] **Step 6:** 承認後に `mix ja.fixtures freeze` を実行し、コミット `test(ja-retrieval): データを凍結`。以後の修正は、理由と修正前後の結果を `fixtures/CORRECTIONS.md` に残す

---

### Task 5: DBの準備

**Files:**
- Create: `scripts/with_db.sh`、`lib/ja_retrieval/db.ex`
- Test: `test/db_test.exs`（`:db`）

**Interfaces:**
- Consumes: `Normalizer.normalize/1`、`Tokenizer.grams/1`、Task 3 の `doc`
- Produces:
  - `DB.connect!() :: pid` — `JR_PG_SOCKET_DIR` または `JR_PG_HOST`、`JR_PG_PORT`、`JR_PG_DATABASE`、`JR_PG_USER`、`JR_PG_PASSWORD` を読む。接続数は1
  - `DB.preflight!(conn) :: %{version: String.t(), encoding: String.t(), ctype: String.t()}`
  - `DB.reset!(conn, [doc]) :: :ok` — 表を作り直して投入する
  - `DB.create_indexes!(conn) :: %{i1: %{ms: float, bytes: integer}, i2: %{ms: float, bytes: integer}}`
  - 表 `ja_retrieval_exp.docs(id text primary key, norm text, grams text[], tsv tsvector)`

- [ ] **Step 1:** `scripts/with_db.sh COMMAND...` を作る。一時ディレクトリに `--locale=C.UTF-8 -E UTF8` で初期化し、TCPを閉じてソケットだけで起動する。環境変数を設定して引数を実行し、その終了コードを返す。`trap` で停止と削除を行う。root の場合、サーバーは `postgres` ユーザーで動かす。`initdb` は `PG_BIN`、未指定なら `/usr/lib/postgresql/*/bin` の最新版を使う
- [ ] **Step 2: 失敗するテストを書く。**
  - 投入した文書数、正規化済みの `norm`、`grams` が期待値と一致する
  - `reset!` を2回呼んでも件数が増えない
  - **`public.keep_me` を先に作り、`reset!` の後も行が残る**
  - ロケール `C`、UTF-8 のDBを別に作って `preflight!` を呼ぶと、`show_trgm` を含むメッセージで例外になる
- [ ] **Step 3:** `scripts/with_db.sh mix test --only db` — 失敗を確認
- [ ] **Step 4: 実装する。**
  - `reset!` は、スキーマの作り直しから投入までを1つのトランザクションで行う。`pg_trgm` は `preflight!` が `CREATE EXTENSION IF NOT EXISTS` で用意し、`reset!` より先に呼ぶ
  - `grams` は `U+001F` で連結して渡し、SQL の `string_to_array` で戻す（長さの違う配列の配列は渡せないため）。空なら空配列にする。1,000件ずつ投入する
  - `tsv` は `to_tsvector('simple', norm)`。I1 は `gin (grams)`、I2 は `gin (norm gin_trgm_ops)`。作成後に `ANALYZE`
- [ ] **Step 5:** 同じコマンドで成功し、終了後に一時ディレクトリとサーバーが残らないことを確認
- [ ] **Step 6:** コミット `feat(ja-retrieval): 使い捨てDBと索引の作成を追加`

---

### Task 6: 検索と忠実度の照合

**Files:**
- Create: `lib/ja_retrieval/corpus.ex`、`lib/ja_retrieval/search.ex`、`lib/ja_retrieval/fidelity.ex`
- Test: `test/search_test.exs`（`:db`）、`test/fidelity_test.exs`

**Interfaces:**
- Consumes: Task 1、2、5
- Produces:
  - `Corpus.build([doc], conn | nil) :: %Corpus{docs: [%{id, norm, tf, len}], stats: %BM25{}, conn: conn | nil}`
  - `Search.run(%Corpus{}, method, String.t()) :: %{results: [{id, number}], fetch_ms: float, score_ms: float, candidates: integer}` — 全件を返し、件数の制限は呼び出し側で行う
  - `method`: `:s1 | :s1_index | :s2 | :s2_index | :s3`
  - `Search.sql(method, String.t()) :: {sql :: String.t(), params :: list} | nil` — メモリ上の方式と、語が取れない場合は `nil`
  - `Fidelity.compare(exact, indexed) :: :ok | {:mismatch, %{missing: [id], extra: [id], first_difference: integer}}`

| 経路 | 処理 |
|---|---|
| `:s1` | Elixir の `String.contains?` で、含まれる語の種類数を数える |
| `:s1_index` | SQL の `LIKE ANY` で候補を選び、一致した語の数を SQL で数える |
| `:s2` | メモリ上の全文書を `BM25.score` で採点する |
| `:s2_index` | `grams && $1::text[]` で `id` と `grams` を取得し、Elixir で数えて `BM25.score` で採点する。統計は `Corpus.stats` を使う |
| `:s3` | `plainto_tsquery('simple', 語)` を `||` で結び、`tsv @@ q` を `ts_rank_cd` で採点する |

- [ ] **Step 1: 失敗するテストを書く。**

```elixir
test "標準の全文検索が落とす語を、部分一致と2文字検索は見つける", %{corpus: c} do
  # D1: "複数の設定更新が競合したため、所有権を分離した。"
  assert ids(c, :s3, "所有権") == []
  assert "D1" in ids(c, :s1, "所有権") and "D1" in ids(c, :s2, "所有権")
end

test "ひらがなだけの質問", %{corpus: c} do
  for m <- [:s1, :s1_index, :s3], do: assert ids(c, m, "どうやるの") == []
  assert Search.run(c, :s2_index, "どうやるの").results == Search.run(c, :s2, "どうやるの").results
end

test "アンダースコアを任意の1文字として扱わない", %{corpus: c} do
  # D2 は "sqlite_busy"、D3 は "sqlitexbusy" を含む
  scores = Map.new(Search.run(c, :s1_index, "SQLITE_BUSY").results)
  assert scores["D2"] == 3
  assert scores["D3"] == 2
end
```

  忠実度の性質テスト: 固定シード `{20261224, 0, 0}` で、漢字・かな・英数字・`_`・`%`・`\` を混ぜた文書300件と質問100件を作る。さらに「する」を全文書の9割に入れ、質問にも加える。`:s1` と `:s1_index`、`:s2` と `:s2_index` が `==` で一致すること。これを `SET LOCAL enable_seqscan = off` の場合と既定の場合の**両方**で確かめる。

  `Fidelity` のテスト: 1件の欠落、余分、順位の入れ替わり、スコアだけの違いを、それぞれ `:mismatch` とする。
- [ ] **Step 2:** `scripts/with_db.sh mix test --include db` — 失敗を確認
- [ ] **Step 3: 実装する。** `LIKE` 用に `\`、`%`、`_` の順でエスケープする。並べ替えは SQL に任せず、必ず `Ranking.sort` を使う。`candidates` は採点した文書数とし、総当たりでは全文書数になる
- [ ] **Step 4:** 同じコマンドで成功を確認
- [ ] **Step 5:** コミット `feat(ja-retrieval): 3方式の検索と忠実度の照合を追加`

---

### Task 7: 評価指標とレポート

**Files:**
- Create: `lib/ja_retrieval/metrics.ex`、`lib/ja_retrieval/evaluation.ex`、`lib/ja_retrieval/report.ex`
- Test: `test/metrics_test.exs`、`test/evaluation_test.exs`、`test/report_test.exs`

**Interfaces:**
- Consumes: `Search.run/3`、`Ranking.rrf/2`、`Fidelity.compare/2`
- Produces:
  - `Metrics.recall([id], required :: [id], k) :: {found :: integer, total :: integer}`
  - `Evaluation.run([query], search_fun, docs) :: [row]`。`search_fun` は `(method, String.t() -> [{id, number}])`
  - `row`: `%{query_id, category, method, mode, top10: [id], found5, found10, total, counter_found, counter_total, missed: [id], returned: integer, chars: integer}`。`mode` は `:single | :requery`、`method` は `:s1 | :s2 | :s3`
  - `Report.render(%{env: map, fidelity: map, rows: [row] | :not_measured, bench: [map] | :not_measured}) :: String.t()`

- [ ] **Step 1: 失敗するテストを書く。**
  - `recall(["a","x","b"], ["a","b","c"], 2) == {1, 3}`、正解0件は `{0, 0}`
  - `:requery` は `query` と言い直しの全順位を RRF で統合してから上位10件を採る。言い直しがなければ順位は `:single` と同じ
  - `chars` は上位10件の原文の文字数の合計。`counter_total` は `required` のうち `counterexample_of` を持つ文書数
  - `no_answer` は再現率の集計に入らず、返却件数の集計に入る
  - レポートは割合に必ず実数を添える（`7/10 (70%)`）。分母0は `—`
  - ある方式が例外を出した場合、その方式だけ `未測定` と理由を表示し、`0%` と表示しない
  - 忠実度が不合格なら、速度の欄は `忠実度が不合格のため非表示` とする
- [ ] **Step 2:** `mix test` — 失敗を確認
- [ ] **Step 3: 実装する。** レポートの節は、環境、忠実度、分類別×方式×1回／再検索の表、`S2だけ`・`S3だけ`・`S1だけ` で見つかった正解、見つからなかった質問の一覧、速度の順とする
- [ ] **Step 4:** `mix test` — 成功を確認
- [ ] **Step 5:** コミット `feat(ja-retrieval): 評価とレポートを追加`

---

### Task 8: 速度測定と一括実行

**Files:**
- Create: `lib/ja_retrieval/synth.ex`、`lib/ja_retrieval/bench.ex`、`lib/mix/tasks/ja.run.ex`、`README.md`
- Test: `test/bench_test.exs`、`test/run_task_test.exs`（`:db`）

**Interfaces:**
- Consumes: Task 3、5、6、7
- Produces:
  - `Synth.docs([doc], count, seed \\ {20261224, 0, 0}) :: [doc]`
  - `Bench.percentile([number], 1..100) :: number` — 最近順位法
  - `Bench.run(conn, [doc], [String.t()], sizes) :: [map]` — 1行に `size, method, p50, p95, db_ms_p50, db_ms_p95, fetch_p50, fetch_p95, score_p50, score_p95, candidates_p50, candidates_max, prep_ms, index_ms, index_bytes, plans`
  - `mix ja.run [--dir fixtures] [--split tune|final] [--skip-bench] [--sizes 1000,10000,100000]`。既定は `final`。出力は `reports/<split>-pg<メジャー版>.md`

- [ ] **Step 1: 失敗するテストを書く。**
  - `percentile(Enum.to_list(1..100), 95) == 95`、`percentile([3], 95) == 3`
  - `Synth.docs` は同じシードで同じ結果になり、指定件数で、IDが重複しない
  - `ja.run` は、凍結されていないデータを `not frozen` で拒否し、検索を実行しない
  - 凍結済みの小さなデータと `--sizes 50` で、レポートに全節が出る。`:s1`、`:s1_index`、`:s2`、`:s2_index` の内訳と候補件数も出る
- [ ] **Step 2:** `scripts/with_db.sh mix test --include db` — 失敗を確認
- [ ] **Step 3: 実装する。**
  - `Synth`: 文書を「。」で文に分け、2〜4文を無作為に組み合わせる
  - `Bench`: 質問は選んだ `split` の全質問。最初の1周を捨て、5周を測る。計時は `System.monotonic_time`。各測定サイズで先に忠実度を照合する
  - DB内の時間は、計測とは別に `EXPLAIN (ANALYZE, FORMAT TEXT)` の `Execution Time` を質問ごとに1回読む。同じ出力から使われた索引名を `plans` に残す
  - 環境欄に、PostgreSQL・Elixir・OTP の版、ロケール、CPU、データのハッシュ、コミットID、未コミット変更の有無を出す
  - `README.md` に、準備、テスト、`scripts/with_db.sh mix ja.run` による再現方法を書く
- [ ] **Step 4:** 同じコマンドで成功を確認。`mix format --check-formatted` と `mix compile --warnings-as-errors` も成功させる
- [ ] **Step 5:** コミット `feat(ja-retrieval): 速度測定と一括実行を追加`

---

### Task 9: 本測定と結論

**Files:** Create: `RESULTS.md`、`results/*.md`（`reports/` から採用した結果の写し）

**Interfaces — Consumes:** 凍結済みの `fixtures/`、`mix ja.run`

- [ ] **Step 1:** `scripts/with_db.sh mix ja.run --split tune --skip-bench` で動作の不具合だけを確認する。検索の定義は変えない。変える必要があれば、先に `DESIGN.md` を更新してコミットする
- [ ] **Step 2:** 全変更をコミットした状態で `scripts/with_db.sh mix ja.run` を実行する。忠実度が不合格なら、原因を直してから全体をやり直す
- [ ] **Step 3: PostgreSQL 18 で確かめる。** `PG_BIN` を18に向けて `mix ja.run --skip-bench` を実行し、再現率と忠実度が16と同じかを比べる。Veteran の Alpine イメージが使えなければ、「Alpine では未確認」と書く
- [ ] **Step 4:** 結果を `results/` に写し、`RESULTS.md` を書く。構成は、結論、3つの問いへの答え、分類別の結果、漏れの一覧と原因、`DESIGN.md` 8章の各行への当てはめ、限界。次の2点を限界に含める
  - `paraphrase` の1回検索で S1 が0になるのは、データの作り方による
  - 速度測定用の文書は語彙が限られ、索引の絞り込みが実データと異なりうる
- [ ] **Step 5:** `RESULTS.md` の数値を `results/` と1つずつ照合する。コミット `docs(ja-retrieval): 測定結果とTASK-11への推奨を追加` の後、プッシュする
