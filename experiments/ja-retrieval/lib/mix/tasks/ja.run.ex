defmodule Mix.Tasks.Ja.Run do
  @shortdoc "凍結済みのデータで、忠実度・想起の有用性・速度を測る"
  @moduledoc """
  使い方: scripts/with_db.sh mix ja.run [オプション]

    * `--dir DIR` — データの場所（既定 `fixtures`）
    * `--split tune|final` — 使う質問（既定 `final`）
    * `--skip-bench` — 速度を測らない
    * `--sizes 1000,10000,100000` — 速度測定の文書数
    * `--out DIR` — 出力先（既定 `reports`）
  """
  use Mix.Task

  alias JaRetrieval.{Bench, Corpus, DB, Evaluation, Fidelity, Fixtures, Plan, Report, Search}

  @switches [dir: :string, split: :string, skip_bench: :boolean, sizes: :string, out: :string]

  @impl true
  def run(args) do
    {opts, []} = OptionParser.parse!(args, strict: @switches)
    dir = opts[:dir] || "fixtures"
    split = opts[:split] || "final"
    if split not in ["tune", "final"], do: Mix.raise("--split は tune か final: #{split}")

    data = Fixtures.load!(dir)

    if not Fixtures.frozen?(dir),
      do: Mix.raise("not frozen: #{dir} は凍結されていません。mix ja.fixtures freeze を実行してください")

    Mix.Task.run("app.start")
    conn = DB.connect!()
    db = DB.preflight!(conn)

    :ok = DB.reset!(conn, data.docs)
    DB.create_indexes!(conn)
    corpus = Corpus.build(data.docs, conn)
    search = &Search.run(corpus, &1, &2).results
    queries = Enum.filter(data.queries, &(&1.split == split))

    fidelity = fidelity(corpus, Enum.flat_map(queries, &[&1.query | &1.reformulations]))
    {rows, failures} = Evaluation.run(queries, search, data.docs)
    {fidelity, bench} = bench(conn, data.docs, queries, fidelity, opts)

    report =
      Report.render(%{
        env: env(db, dir, split),
        fidelity: fidelity,
        rows: rows,
        failures: failures,
        bench: bench
      })

    major = db.version |> String.split(".") |> hd()
    path = Path.join(opts[:out] || "reports", "#{split}-pg#{major}.md")
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, report)
    Mix.shell().info("wrote #{path}")
  end

  # 小さなデータでは PostgreSQL が索引を使わないことが多い。索引そのものを確かめるため、
  # 既定の計画に加えて、索引を強制した場合も照合する。
  defp fidelity(corpus, queries) do
    forced =
      Plan.force_index(corpus.conn, fn tx ->
        %{corpus | conn: tx}
        |> check(queries)
        |> Map.new(fn {method, result} -> {:"#{method}_forced", result} end)
      end)

    corpus |> check(queries) |> Map.merge(forced)
  end

  defp check(corpus, queries) do
    (&Search.run(corpus, &1, &2).results)
    |> Fidelity.check(queries)
    |> Map.new(fn {method, result} ->
      {method, Map.put(result, :index_used, Plan.index_used(corpus.conn, method, queries))}
    end)
  end

  defp bench(conn, docs, queries, fidelity, opts) do
    if opts[:skip_bench] || not Fidelity.passed?(fidelity) do
      {fidelity, :not_measured}
    else
      sizes =
        (opts[:sizes] || "1000,10000,100000")
        |> String.split(",")
        |> Enum.map(&String.to_integer/1)

      case Bench.run(conn, docs, Enum.map(queries, & &1.query), sizes) do
        {:ok, rows} -> {fidelity, rows}
        {:fidelity_failed, failed} -> {failed, :not_measured}
      end
    end
  end

  defp env(db, dir, split) do
    %{
      "PostgreSQL" => db.version,
      "ロケール" => "#{db.ctype} / #{db.encoding}",
      "Elixir" => System.version(),
      "OTP" => System.otp_release(),
      "CPU" => "#{cpu()}（論理#{System.schedulers_online()}コア）",
      "質問の区分" => split,
      "データのハッシュ" => Fixtures.digest(dir),
      "コミット" => git(["rev-parse", "HEAD"]),
      "未コミットの変更" => if(git(["status", "--porcelain", "--", "."]) == "", do: "なし", else: "あり")
    }
  end

  defp cpu do
    with {:ok, info} <- File.read("/proc/cpuinfo"),
         [_, name] <- Regex.run(~r/model name\s*:\s*(.+)/, info) do
      name
    else
      _ -> :system_architecture |> :erlang.system_info() |> to_string()
    end
  end

  defp git(args) do
    case System.cmd("git", args, stderr_to_stdout: true) do
      {output, 0} -> String.trim(output)
      {_, _} -> "不明"
    end
  end
end
