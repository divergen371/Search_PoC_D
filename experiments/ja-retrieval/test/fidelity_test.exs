defmodule JaRetrieval.FidelityTest do
  use ExUnit.Case, async: true
  alias JaRetrieval.Fidelity

  @exact [{"a", 3.0}, {"b", 2.0}, {"c", 1.0}]

  test "完全に同じ場合だけ合格とする" do
    assert Fidelity.compare(@exact, @exact) == :ok
    assert Fidelity.compare([], []) == :ok
  end

  test "候補を1件落とした索引を不合格にする" do
    assert Fidelity.compare(@exact, List.delete_at(@exact, 1)) ==
             {:mismatch, %{missing: ["b"], extra: [], first_difference: 1}}
  end

  test "余分、順位、スコアだけの違いを不合格にする" do
    assert {:mismatch, %{missing: [], extra: ["z"], first_difference: 3}} =
             Fidelity.compare(@exact, @exact ++ [{"z", 0.5}])

    swapped = [{"b", 2.0}, {"a", 3.0}, {"c", 1.0}]

    assert {:mismatch, %{missing: [], extra: [], first_difference: 0}} =
             Fidelity.compare(@exact, swapped)

    rescored = List.replace_at(@exact, 2, {"c", 1.0000001})

    assert {:mismatch, %{missing: [], extra: [], first_difference: 2}} =
             Fidelity.compare(@exact, rescored)
  end
end
