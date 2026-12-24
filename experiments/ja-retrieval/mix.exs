defmodule JaRetrieval.MixProject do
  use Mix.Project

  def project do
    [
      app: :ja_retrieval,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: [{:postgrex, "~> 0.19"}]
    ]
  end

  def application, do: [extra_applications: [:logger, :crypto]]

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]
end
