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

  setup do
    previous_config = Application.get_env(:butler, Butler)

    Application.put_env(:butler, Butler,
      web_search: [
        adapter: FakeAdapter,
        api_key: "test-key",
        max_results: 3
      ]
    )

    on_exit(fn ->
      if previous_config do
        Application.put_env(:butler, Butler, previous_config)
      else
        Application.delete_env(:butler, Butler)
      end
    end)

    :ok
  end

  test "reports when web search is configured" do
    assert Butler.WebSearch.configured?()
  end

  test "built-in web search tool returns grounded content and sources" do
    assert {:ok, result} =
             WebSearch.execute(%{"query" => "2025 elite eight", "max_results" => 2}, %{})

    assert result.content =~ "Top grounded answer"
    assert result.content =~ "Example source"
    assert result.content =~ "https://example.com/result"
    assert result.query == "2025 elite eight"
    assert Enum.count(result.sources) == 1
  end
end
