defmodule JaRetrieval.BM25 do
  @moduledoc "BM25 の統計と採点。総当たりと索引ありの両方が、この関数を使う。"

  @k1 1.2
  @b 0.75

  defstruct n: 0, avgdl: 0.0, df: %{}

  @type t :: %__MODULE__{
          n: non_neg_integer,
          avgdl: float,
          df: %{String.t() => pos_integer}
        }

  @spec stats([[String.t()]]) :: t
  def stats([]), do: %__MODULE__{}

  def stats(docs) do
    n = length(docs)

    %__MODULE__{
      n: n,
      avgdl: (docs |> Enum.map(&length/1) |> Enum.sum()) / n,
      df: docs |> Enum.flat_map(&Enum.uniq/1) |> Enum.frequencies()
    }
  end

  @doc "質問側の重複を除き、出現順に足す（経路ごとの浮動小数の差を防ぐ）。"
  @spec score(t, %{String.t() => pos_integer}, non_neg_integer, [String.t()]) :: float
  def score(%__MODULE__{} = stats, tf, len, query_grams) do
    query_grams
    |> Enum.uniq()
    |> Enum.reduce(0.0, fn gram, acc ->
      case tf do
        %{^gram => freq} ->
          norm = @k1 * (1 - @b + @b * len / stats.avgdl)
          acc + idf(stats, gram) * freq * (@k1 + 1) / (freq + norm)

        _ ->
          acc
      end
    end)
  end

  defp idf(%{n: n, df: df}, gram) do
    count = Map.get(df, gram, 0)
    :math.log(1 + (n - count + 0.5) / (count + 0.5))
  end
end
