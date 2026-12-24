defmodule JaRetrieval.Tokenizer do
  @moduledoc "2文字索引用の分割（`grams`）と、語の取り出し（`terms`）。"

  alias JaRetrieval.Normalizer

  # `\p{Han}` は「、」「。」などにも一致する（Script_Extensions）ため、`sc:` で限定する。
  defp gram_runs, do: ~r/[\p{sc:Han}\p{sc:Hiragana}\p{sc:Katakana}ー]+|[a-z0-9_]+/u
  defp term_runs, do: ~r/\p{sc:Han}+|[\p{sc:Katakana}ー]+|[a-z0-9_]+/u
  defp single_char, do: ~r/\A[\p{sc:Han}\p{sc:Hiragana}\p{sc:Katakana}ーa-z0-9]\z/u

  @doc "重複を残し、出現順に返す。"
  @spec grams(String.t()) :: [String.t()]
  def grams(text) do
    text
    |> Normalizer.normalize()
    |> runs(gram_runs())
    |> Enum.flat_map(fn run -> if ascii?(run), do: identifier(run), else: bigrams(run) end)
  end

  @doc "2文字以上の語を、重複なしで出現順に返す。質問全体が1文字ならその文字を返す。"
  @spec terms(String.t()) :: [String.t()]
  def terms(text) do
    normalized = text |> Normalizer.normalize() |> String.trim()

    if normalized =~ single_char() do
      [normalized]
    else
      normalized
      |> runs(term_runs())
      |> Enum.flat_map(fn run -> if ascii?(run), do: identifier(run), else: [run] end)
      |> Enum.filter(&(String.length(&1) >= 2))
      |> Enum.uniq()
    end
  end

  defp runs(text, regex), do: regex |> Regex.scan(text) |> List.flatten()

  defp ascii?(<<first, _::binary>>), do: first < 128

  defp identifier(run) do
    case String.split(run, "_", trim: true) do
      [] -> []
      [^run] -> [run]
      parts -> [run | parts]
    end
  end

  defp bigrams(run) do
    case String.codepoints(run) do
      [single] -> [single]
      chars -> Enum.zip_with(chars, tl(chars), &(&1 <> &2))
    end
  end
end
