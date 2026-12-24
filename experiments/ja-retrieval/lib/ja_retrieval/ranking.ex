defmodule JaRetrieval.Ranking do
  @moduledoc "全方式で共通の並べ替えと、RRF による順位の統合。"

  @type scored :: {String.t(), number}

  @spec sort([scored]) :: [scored]
  def sort(scored) do
    scored
    |> Enum.reject(fn {_id, score} -> score == 0 end)
    |> Enum.sort_by(fn {id, score} -> {-score, id} end)
  end

  @spec rrf([[scored]], pos_integer) :: [scored]
  def rrf(rankings, k \\ 60) do
    rankings
    |> Enum.flat_map(fn ranking ->
      ranking |> Enum.with_index(1) |> Enum.map(fn {{id, _}, rank} -> {id, rank} end)
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    # 順位を並べてから足し、リストの順番で合計が変わらないようにする。
    |> Enum.map(fn {id, ranks} ->
      {id, ranks |> Enum.sort() |> Enum.map(&(1 / (k + &1))) |> Enum.sum()}
    end)
    |> sort()
  end
end
