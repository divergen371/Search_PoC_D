defmodule JaRetrieval.Metrics do
  @moduledoc "想起の指標。割合にせず、見つけた数と総数の組で返す。"

  @spec recall([String.t()], [String.t()], pos_integer) :: {non_neg_integer, non_neg_integer}
  def recall(ranked, required, k) do
    top = Enum.take(ranked, k)
    {Enum.count(required, &(&1 in top)), length(required)}
  end
end
