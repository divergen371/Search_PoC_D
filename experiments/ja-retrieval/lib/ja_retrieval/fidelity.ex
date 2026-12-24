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

  @pairs [s1_index: :s1, s2_index: :s2]

  @doc "質問の一覧で、索引ありの経路をそれぞれの総当たりと照合する。"
  @spec check((atom, String.t() -> [Ranking.scored()]), [String.t()]) :: %{
          atom => %{checked: non_neg_integer, mismatches: [{String.t(), mismatch}]}
        }
  def check(search_fun, queries) do
    Map.new(@pairs, fn {indexed, exact} ->
      mismatches =
        Enum.flat_map(queries, fn query ->
          case compare(search_fun.(exact, query), search_fun.(indexed, query)) do
            :ok -> []
            {:mismatch, detail} -> [{query, detail}]
          end
        end)

      {indexed, %{checked: length(queries), mismatches: mismatches}}
    end)
  end

  @doc "すべての経路で不一致がないか。"
  @spec passed?(map) :: boolean
  def passed?(fidelity), do: Enum.all?(fidelity, fn {_, result} -> result.mismatches == [] end)

  defp ids(results), do: Enum.map(results, &elem(&1, 0))

  defp common_prefix(left, right),
    do: left |> Enum.zip(right) |> Enum.take_while(fn {a, b} -> a == b end) |> length()
end
