defmodule JaRetrieval.Normalizer do
  @moduledoc "全方式で共通の正規化（NFKC の後に小文字化）。長音の揺れは吸収しない。"

  @spec normalize(String.t()) :: String.t()
  def normalize(text), do: text |> String.normalize(:nfkc) |> String.downcase()
end
