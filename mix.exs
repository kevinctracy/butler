defmodule Butler.MixProject do
  use Mix.Project

  def project do
    [
      app: :butler,
      version: "0.1.0",
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      description: description(),
      package: package()
    ]
  end

  def application do
    [
      extra_applications: [:logger]
    ]
  end

  def cli do
    [
      preferred_envs: [precommit: :test]
    ]
  end

  defp deps do
    [
      {:req, "~> 0.7"},
      {:jason, "~> 1.4"}
    ]
  end

  defp aliases do
    [
      setup: ["deps.get"],
      precommit: ["compile --warnings-as-errors", "deps.unlock --unused", "format", "test"]
    ]
  end

  defp description do
    "Provider-flexible assistant orchestration for Elixir applications."
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"Docs" => "https://hexdocs.pm/butler"},
      files: ["lib/butler.ex", "lib/butler", "mix.exs", "README.md", "docs"]
    ]
  end
end
