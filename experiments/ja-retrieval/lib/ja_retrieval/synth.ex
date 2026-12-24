defmodule JaRetrieval.Synth do
  @moduledoc "速度測定専用の文書。架空文書の文を無作為に組み合わせる。想起の評価には使わない。"

  @spec docs([JaRetrieval.Fixtures.doc()], pos_integer, {integer, integer, integer}) ::
          [JaRetrieval.Fixtures.doc()]
  def docs(source, count, seed \\ {20_261_224, 0, 0}) do
    sentences =
      source
      |> Enum.flat_map(&String.split(&1.text, "。", trim: true))
      |> Enum.uniq()
      |> List.to_tuple()

    {docs, _state} =
      Enum.map_reduce(1..count, :rand.seed_s(:exsss, seed), fn index, state ->
        {extra, state} = :rand.uniform_s(3, state)

        {parts, state} =
          Enum.map_reduce(0..extra, state, fn _, state ->
            {pick, state} = :rand.uniform_s(tuple_size(sentences), state)
            {elem(sentences, pick - 1) <> "。", state}
          end)

        id = "S" <> String.pad_leading(Integer.to_string(index), 7, "0")
        {%{id: id, kind: "case", text: Enum.join(parts), counterexample_of: nil}, state}
      end)

    docs
  end
end
