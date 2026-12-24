defmodule JaRetrieval.MetricsTest do
  use ExUnit.Case, async: true
  alias JaRetrieval.Metrics

  test "上位k件に入った正解と、正解の総数を返す" do
    assert Metrics.recall(["a", "x", "b"], ["a", "b", "c"], 2) == {1, 3}
    assert Metrics.recall(["a", "x", "b"], ["a", "b", "c"], 10) == {2, 3}
    assert Metrics.recall([], ["a"], 5) == {0, 1}
    assert Metrics.recall(["a"], [], 5) == {0, 0}
  end
end
