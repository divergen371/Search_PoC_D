defmodule JaRetrieval.Corpus do
  @moduledoc "検索に使う文書。分割と出現回数の集計を済ませてメモリに置く。"

  alias JaRetrieval.{BM25, Normalizer, Tokenizer}

  @enforce_keys [:docs, :stats, :conn]
  defstruct [:docs, :stats, :conn]

  @type entry :: %{
          id: String.t(),
          norm: String.t(),
          tf: %{String.t() => pos_integer},
          len: non_neg_integer
        }
  @type t :: %__MODULE__{docs: [entry], stats: BM25.t(), conn: Postgrex.conn() | nil}

  @spec build([JaRetrieval.Fixtures.doc()], Postgrex.conn() | nil) :: t
  def build(docs, conn) do
    grams = Enum.map(docs, &Tokenizer.grams(&1.text))

    entries =
      Enum.zip_with(docs, grams, fn doc, list ->
        %{
          id: doc.id,
          norm: Normalizer.normalize(doc.text),
          tf: Enum.frequencies(list),
          len: length(list)
        }
      end)

    %__MODULE__{docs: entries, stats: BM25.stats(grams), conn: conn}
  end
end
