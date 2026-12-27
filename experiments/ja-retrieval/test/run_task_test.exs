defmodule JaRetrieval.RunTaskTest do
  use ExUnit.Case, async: false
  alias JaRetrieval.Fixtures

  @moduletag :db
  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    for file <- ["corpus.jsonl", "queries.jsonl"],
        do: File.cp!("test/support/fixtures/#{file}", Path.join(dir, file))

    shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(shell) end)
    %{args: ["--dir", dir, "--out", Path.join(dir, "out")], out: Path.join(dir, "out")}
  end

  test "凍結されていないデータを拒否する", %{args: args, out: out} do
    assert_raise Mix.Error, ~r/not frozen/, fn -> Mix.Tasks.Ja.Run.run(args) end
    refute File.exists?(out)
  end

  test "1つのコマンドで全節を出力する", %{tmp_dir: dir, args: args, out: out} do
    Fixtures.write_digest!(dir)
    Mix.Tasks.Ja.Run.run(args ++ ["--sizes", "50"])

    assert [file] = File.ls!(out)
    assert file =~ ~r/^final-pg\d+\.md$/
    text = File.read!(Path.join(out, file))

    for heading <- ["環境", "索引の忠実度", "想起の有用性", "速度"], do: assert(text =~ "## " <> heading)
    for name <- ["S1", "S1（索引あり）", "S2", "S2（索引あり）"], do: assert(text =~ "| 50 | #{name} |")

    for item <- ~w(PostgreSQL Elixir OTP ロケール CPU データのハッシュ コミット 未コミットの変更),
        do: assert(text =~ "| #{item} |")

    # 索引を強制した照合では、語が取れる質問すべてが索引を通る。
    assert text =~ ~r/S1（索引を強制） \| (\d+) \| \d+\/\1 \(\d+%\) \| 0 \| 合格/
    assert text =~ ~r/S2（索引を強制） \| (\d+) \| \1\/\1 \(100%\) \| 0 \| 合格/
    assert text =~ Fixtures.digest(dir)
    refute text =~ "未測定"
    # 調整用の質問（U3）は含めない。
    refute text =~ "U3"
  end

  test "調整用だけを測り、速度を省ける", %{tmp_dir: dir, args: args, out: out} do
    Fixtures.write_digest!(dir)
    Mix.Tasks.Ja.Run.run(args ++ ["--split", "tune", "--skip-bench"])
    [file] = File.ls!(out)
    assert file =~ ~r/^tune-pg/
    assert File.read!(Path.join(out, file)) =~ ~r/## 速度\n\n未測定/
  end

  test "未知の split を拒否する", %{args: args} do
    assert_raise Mix.Error, ~r/split/, fn ->
      Mix.Tasks.Ja.Run.run(args ++ ["--split", "all"])
    end
  end
end
