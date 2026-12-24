defmodule Mix.Tasks.Ja.Fixtures do
  @shortdoc "データを検査（check）、または凍結（freeze）する"
  @moduledoc "使い方: mix ja.fixtures check|freeze [--dir DIR]"
  use Mix.Task

  alias JaRetrieval.Fixtures

  @impl true
  def run(args) do
    {opts, commands} = OptionParser.parse!(args, strict: [dir: :string])
    dir = opts[:dir] || "fixtures"

    case commands do
      ["check"] ->
        check!(dir)

      ["freeze"] ->
        check!(dir)
        Fixtures.write_digest!(dir)
        Mix.shell().info("frozen: #{Fixtures.digest(dir)}")

      _ ->
        Mix.raise(@moduledoc)
    end
  end

  defp check!(dir) do
    data = Fixtures.load!(dir)

    case Fixtures.check_balance(data) do
      [] -> Mix.shell().info("OK: #{length(data.docs)} docs, #{length(data.queries)} queries")
      problems -> Mix.raise(Enum.join(problems, "\n"))
    end
  end
end
