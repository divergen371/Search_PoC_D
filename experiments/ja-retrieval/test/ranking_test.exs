defmodule JaRetrieval.RankingTest do
  use ExUnit.Case, async: true
  alias JaRetrieval.Ranking

  test "同点は文書ID順、0は除く" do
    assert Ranking.sort([{"b", 1}, {"a", 1}, {"c", 2}, {"d", 0}]) == [
             {"c", 2},
             {"a", 1},
             {"b", 1}
           ]

    assert Ranking.sort([{"a", 0.0}]) == []
  end

  test "RRF" do
    [{"a", a}, {"b", b}] = Ranking.rrf([[{"a", 9}, {"b", 1}], [{"b", 5}, {"a", 1}]])
    assert_in_delta a, 1 / 61 + 1 / 62, 1.0e-12
    assert a == b
    assert Ranking.rrf([[], [{"x", 3}]]) == [{"x", 1 / 61}]
  end
end
