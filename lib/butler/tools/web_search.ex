defmodule Butler.Tools.WebSearch do
  @moduledoc """
  Built-in Butler tool for grounded web search.

  Add this module to a host app's Butler tool registry to let the model look
  up current or external facts through a configured search adapter.
  """

  @behaviour Butler.Tool

  alias Butler.WebSearch

  @impl true
  def definition do
    %{
      name: :web_search,
      description:
        "Search the web for current or external factual information and return grounded results with source URLs.",
      scope: :read,
      input_schema: %{
        type: "object",
        properties: %{
          query: %{type: "string", description: "What to search for on the web."},
          max_results: %{
            type: "integer",
            description: "Optional maximum number of results to return."
          },
          topic: %{type: "string", description: "Optional topic, such as general or news."},
          time_range: %{
            type: "string",
            description: "Optional recency window such as day, week, month, or year."
          },
          include_domains: %{
            type: "array",
            items: %{type: "string"},
            description: "Optional domain allowlist."
          },
          exclude_domains: %{
            type: "array",
            items: %{type: "string"},
            description: "Optional domain denylist."
          }
        },
        required: ["query"]
      }
    }
  end

  @impl true
  def execute(params, context) do
    web_search_opts =
      context[:web_search] ||
        get_in(context, [:exec_context, :context, :web_search]) ||
        []

    opts = Keyword.merge(List.wrap(web_search_opts), search_options(params))

    case WebSearch.search(query(params), opts) do
      {:ok, result} ->
        {:ok,
         %{
           content: render_content(result),
           query: result.query,
           answer: result.answer,
           results: result.results,
           sources: Enum.map(result.results, &Map.take(&1, [:title, :url, :score]))
         }}

      {:error, :missing_query} ->
        {:ok, %{content: "I need a search query before I can use web search."}}

      {:error, :web_search_not_configured} ->
        {:ok, %{content: "Web search is not configured for this Butler deployment yet."}}

      {:error, :missing_api_key} ->
        {:ok, %{content: "Web search is configured without an API key, so I cannot use it yet."}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp query(params) do
    Map.get(params, "query") || Map.get(params, :query) || ""
  end

  defp search_options(params) do
    []
    |> maybe_put(:max_results, integer_param(params, "max_results"))
    |> maybe_put(:topic, string_param(params, "topic"))
    |> maybe_put(:time_range, string_param(params, "time_range"))
    |> maybe_put(:include_domains, list_param(params, "include_domains"))
    |> maybe_put(:exclude_domains, list_param(params, "exclude_domains"))
  end

  defp render_content(%{answer: answer, results: results})
       when is_binary(answer) and answer != "" do
    [answer, render_sources(results)]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
  end

  defp render_content(%{results: results}) do
    case render_sources(results) do
      "" -> "No web results were returned."
      sources -> sources
    end
  end

  defp render_sources(results) do
    results
    |> Enum.take(5)
    |> Enum.with_index(1)
    |> Enum.map_join("\n", fn {result, index} ->
      title = result[:title] || "Untitled source"
      url = result[:url] || ""
      content = result[:content] || ""

      "#{index}. #{title}\n#{url}\n#{content}"
    end)
  end

  defp string_param(params, key) do
    value = Map.get(params, key) || Map.get(params, String.to_atom(key))

    case value do
      value when is_binary(value) ->
        case String.trim(value) do
          "" -> nil
          trimmed -> trimmed
        end

      _other ->
        nil
    end
  end

  defp integer_param(params, key) do
    case Map.get(params, key) || Map.get(params, String.to_atom(key)) do
      value when is_integer(value) ->
        value

      value when is_binary(value) ->
        case Integer.parse(String.trim(value)) do
          {integer, ""} -> integer
          _other -> nil
        end

      _other ->
        nil
    end
  end

  defp list_param(params, key) do
    case Map.get(params, key) || Map.get(params, String.to_atom(key)) do
      values when is_list(values) -> values
      value when is_binary(value) -> [value]
      _other -> nil
    end
  end

  defp maybe_put(options, _key, nil), do: options
  defp maybe_put(options, _key, []), do: options
  defp maybe_put(options, key, value), do: Keyword.put(options, key, value)
end
