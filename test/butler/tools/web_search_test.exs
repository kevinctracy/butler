defmodule Butler.Tools.WebSearchTest do
  use ExUnit.Case, async: true

  alias Butler.Tools.WebSearch

  defmodule FakeAdapter do
    @behaviour Butler.WebSearch.Adapter

    @impl true
    def search(query, opts) do
      {:ok,
       %{
         query: query,
         answer: "Top grounded answer for #{query}",
         results: [
           %{
             title: "Example source",
             url: "https://example.com/result",
             content: "Example summary",
             score: 0.97
           }
         ],
         options: opts
       }}
    end
  end

  @web_search_opts [
    adapter: FakeAdapter,
    api_key: "test-key",
    max_results: 3
  ]

  test "reports when web search is configured" do
    assert Butler.WebSearch.configured?(@web_search_opts)
  end

  test "built-in web search tool returns grounded content and sources" do
    assert {:ok, result} =
             WebSearch.execute(
               %{"query" => "2025 elite eight", "max_results" => 2},
               %{web_search: @web_search_opts}
             )

    assert result.content =~ "Top grounded answer"
    assert result.content =~ "Example source"
    assert result.content =~ "https://example.com/result"
    assert result.query == "2025 elite eight"
    assert Enum.count(result.sources) == 1
  end
end
