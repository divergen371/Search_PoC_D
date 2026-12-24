defmodule JaRetrieval.Fixtures do
  @moduledoc "文書と質問の読み込み、検査、凍結の確認。"

  alias JaRetrieval.{Normalizer, Tokenizer}

  @files ["corpus.jsonl", "queries.jsonl"]
  @frozen "FROZEN.sha256"
  @kinds ~w(principle case observation)
  @splits ~w(tune final)

  # 分類 => {全件数, うち調整用}
  @quota [
    short_ja: {8, 3},
    identifier: {8, 3},
    mixed: {7, 2},
    variant: {7, 2},
    typo: {6, 2},
    paraphrase: {10, 4},
    counterexample: {7, 2},
    no_answer: {7, 2}
  ]
  @categories Enum.map(@quota, fn {name, _} -> Atom.to_string(name) end)

  @type doc :: %{
          id: String.t(),
          kind: String.t(),
          text: String.t(),
          counterexample_of: String.t() | nil
        }
  @type query :: %{
          id: String.t(),
          category: String.t(),
          split: String.t(),
          query: String.t(),
          reformulations: [String.t()],
          required: [String.t()],
          related: [String.t()],
          distractors: [String.t()]
        }

  @spec categories() :: [String.t()]
  def categories, do: @categories

  @spec load!(Path.t()) :: %{docs: [doc], queries: [query]}
  def load!(dir) do
    docs = dir |> read_lines("corpus.jsonl") |> Enum.map(&parse_doc/1)
    check_unique!(docs)
    by_id = Map.new(docs, fn {_at, doc} -> {doc.id, doc} end)

    for {at, %{counterexample_of: target}} <- docs,
        target != nil,
        do: check_known!(at, [target], by_id)

    queries = dir |> read_lines("queries.jsonl") |> Enum.map(&parse_query/1)
    check_unique!(queries)
    Enum.each(queries, &check_query!(&1, by_id))

    %{docs: Enum.map(docs, &elem(&1, 1)), queries: Enum.map(queries, &elem(&1, 1))}
  end

  @doc "本番データだけに求める条件の違反一覧。"
  @spec check_balance(%{docs: [doc], queries: [query]}) :: [String.t()]
  def check_balance(%{docs: docs, queries: queries}) do
    texts = Map.new(docs, &{&1.id, Normalizer.normalize(&1.text)})

    count_problem("docs", 200, length(docs)) ++
      count_problem("queries", 60, length(queries)) ++
      Enum.flat_map(@quota, &quota_problem(&1, queries)) ++
      Enum.flat_map(queries, &query_problems(&1, texts))
  end

  @spec digest(Path.t()) :: String.t()
  def digest(dir) do
    bytes = Enum.map(@files, &File.read!(Path.join(dir, &1)))
    :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)
  end

  @spec write_digest!(Path.t()) :: :ok
  def write_digest!(dir), do: File.write!(Path.join(dir, @frozen), digest(dir) <> "\n")

  @spec frozen?(Path.t()) :: boolean
  def frozen?(dir) do
    case File.read(Path.join(dir, @frozen)) do
      {:ok, saved} -> String.trim(saved) == digest(dir)
      {:error, _} -> false
    end
  end

  defp read_lines(dir, file) do
    dir
    |> Path.join(file)
    |> File.read!()
    |> String.split("\n")
    |> Enum.with_index(1)
    |> Enum.reject(fn {line, _} -> String.trim(line) == "" end)
    |> Enum.map(fn {line, number} ->
      at = "#{file}:#{number}"

      case JSON.decode(line) do
        {:ok, %{} = map} -> {at, map}
        _ -> fail!(at, "invalid json")
      end
    end)
  end

  defp parse_doc({at, map}) do
    {at,
     %{
       id: string!(at, map, "id"),
       kind: at |> string!(map, "kind") |> one_of!(at, @kinds, "kind"),
       text: string!(at, map, "text"),
       counterexample_of: map["counterexample_of"]
     }}
  end

  defp parse_query({at, map}) do
    {at,
     %{
       id: string!(at, map, "id"),
       category: at |> string!(map, "category") |> one_of!(at, @categories, "category"),
       split: at |> string!(map, "split") |> one_of!(at, @splits, "split"),
       query: string!(at, map, "query"),
       reformulations: list!(at, map, "reformulations"),
       required: list!(at, map, "required"),
       related: list!(at, map, "related"),
       distractors: list!(at, map, "distractors")
     }}
  end

  defp string!(at, map, key) do
    case map[key] do
      value when is_binary(value) and value != "" -> value
      _ -> fail!(at, "missing #{key}")
    end
  end

  defp list!(at, map, key) do
    value = map[key]

    if is_list(value) and Enum.all?(value, &(is_binary(&1) and &1 != "")),
      do: value,
      else: fail!(at, "missing #{key}")
  end

  defp one_of!(value, at, allowed, name) do
    if value in allowed, do: value, else: fail!(at, "unknown #{name} #{value}")
  end

  defp check_unique!(entries) do
    Enum.reduce(entries, MapSet.new(), fn {at, %{id: id}}, seen ->
      if id in seen, do: fail!(at, "duplicate id #{id}")
      MapSet.put(seen, id)
    end)
  end

  defp check_known!(at, ids, by_id) do
    for id <- ids, not is_map_key(by_id, id), do: fail!(at, "unknown document #{id}")
  end

  defp check_query!({at, query}, by_id) do
    check_known!(at, query.required ++ query.related ++ query.distractors, by_id)
    if length(query.reformulations) > 2, do: fail!(at, "too many reformulations")

    case {query.category, query.required} do
      {"no_answer", []} -> :ok
      {"no_answer", _} -> fail!(at, "required must be empty for no_answer")
      {_, []} -> fail!(at, "required must not be empty")
      {"counterexample", required} -> check_counterexample!(at, required, by_id)
      _ -> :ok
    end
  end

  defp check_counterexample!(at, required, by_id) do
    if not Enum.any?(required, &(by_id[&1].counterexample_of in required)),
      do: fail!(at, "required must include a claim and its counterexample")
  end

  defp count_problem(_name, expected, expected), do: []
  defp count_problem(name, expected, got), do: ["#{name}: expected #{expected}, got #{got}"]

  defp quota_problem({name, {total, tune}}, queries) do
    in_category = Enum.filter(queries, &(&1.category == Atom.to_string(name)))
    got = {length(in_category), Enum.count(in_category, &(&1.split == "tune"))}

    if got == {total, tune},
      do: [],
      else: [
        "#{name}: expected #{total} (tune #{tune}), got #{elem(got, 0)} (tune #{elem(got, 1)})"
      ]
  end

  defp query_problems(%{category: "no_answer"}, _texts), do: []

  defp query_problems(query, texts) do
    distractors =
      if query.distractors == [], do: ["#{query.id}: distractors must not be empty"], else: []

    distractors ++ paraphrase_problems(query, texts)
  end

  defp paraphrase_problems(%{category: "paraphrase"} = query, texts) do
    terms = Tokenizer.terms(query.query)

    for id <- query.required,
        shared = Enum.filter(terms, &String.contains?(texts[id], &1)),
        shared != [],
        do: "#{query.id}: paraphrase shares terms with #{id}: #{Enum.join(shared, ", ")}"
  end

  defp paraphrase_problems(_query, _texts), do: []

  defp fail!(at, message), do: raise(ArgumentError, "#{at}: #{message}")
end
