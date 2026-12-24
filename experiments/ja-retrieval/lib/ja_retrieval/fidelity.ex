defmodule JaRetrieval.Fidelity do
  @moduledoc "索引ありの結果を、総当たりの結果と全件・順位・スコアまで照合する。"

  alias JaRetrieval.Ranking

  @type mismatch :: %{
          missing: [String.t()],
          extra: [String.t()],
          first_difference: non_neg_integer
        }

  @spec compare([Ranking.scored()], [Ranking.scored()]) :: :ok | {:mismatch, mismatch}
  def compare(exact, indexed) do
    if exact == indexed do
      :ok
    else
      {exact_ids, indexed_ids} = {ids(exact), ids(indexed)}

      {:mismatch,
       %{
         missing: exact_ids -- indexed_ids,
         extra: indexed_ids -- exact_ids,
         first_difference: common_prefix(exact, indexed)
       }}
    end
  end

  defp ids(results), do: Enum.map(results, &elem(&1, 0))

  defp common_prefix(left, right),
    do: left |> Enum.zip(right) |> Enum.take_while(fn {a, b} -> a == b end) |> length()
end
