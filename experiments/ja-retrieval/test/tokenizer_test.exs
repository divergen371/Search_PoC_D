defmodule JaRetrieval.TokenizerTest do
  use ExUnit.Case, async: true
  import JaRetrieval.Tokenizer

  test "2文字への分割" do
    assert grams("設計のA_b") == ["設計", "計の", "a_b", "a", "b"]
    assert grams("設計設計") == ["設計", "計設", "設計"]
    assert grams("型") == ["型"]
    assert grams("A型B") == ["a", "型", "b"]
    assert grams("、。!?") == [] and grams("") == []
  end

  test "語への分割" do
    assert terms("ＳＱＬＩＴＥ_BUSYで所有権が競合") ==
             ["sqlite_busy", "sqlite", "busy", "所有権", "競合"]

    assert terms("設定ファイルの更新、更新") == ["設定", "ファイル", "更新"]
    assert terms("人々のサーバー") == ["人々", "サーバー"]
    assert terms("どうやるの") == []
    assert terms("型とは何か") == []
    assert terms(" 型 ") == ["型"]
  end

  test "表記の統一" do
    assert terms("ｻｰﾊﾞｰ") == ["サーバー"]
    assert terms("サーハ\u3099ー") == ["サーバー"]
    refute terms("サーバ") == terms("サーバー")
  end

  test "アンダースコアだけの文字列は捨てる" do
    assert grams("__") == [] and terms("__") == []
    assert grams("_a_") == ["_a_", "a"]
  end
end
