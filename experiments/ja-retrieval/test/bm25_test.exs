defmodule JaRetrieval.BM25Test do
  use ExUnit.Case, async: true
  alias JaRetrieval.BM25

  test "手計算と一致する" do
    s = BM25.stats([~w(ab bc), ~w(ab ab cd de)])
    assert_in_delta BM25.score(s, %{"ab" => 1, "bc" => 1}, 2, ["ab"]), 0.211109, 1.0e-6

    assert_in_delta BM25.score(s, %{"ab" => 2, "cd" => 1, "de" => 1}, 4, ["ab"]),
                    0.229204,
                    1.0e-6

    assert BM25.score(s, %{"ab" => 1}, 1, ["zz"]) == 0.0

    assert BM25.score(s, %{"ab" => 1}, 1, ["ab", "ab"]) ==
             BM25.score(s, %{"ab" => 1}, 1, ["ab"])
  end

  test "文書が0件、または全文書が空でも落ちない" do
    assert BM25.stats([]).n == 0
    assert BM25.score(BM25.stats([[], []]), %{}, 0, ["ab"]) == 0.0
  end
end
