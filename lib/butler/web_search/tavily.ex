defmodule Butler.WebSearch.Tavily do
  @moduledoc """
  Tavily-backed web search adapter for Butler.
  """

  @behaviour Butler.WebSearch.Adapter

  @default_api_base "https://api.tavily.com/search"

  @impl true
  def search(query, opts) when is_binary(query) do
    api_key = opts[:api_key]

    if blank?(api_key) do
      {:error, "Tavily API key is not configured. Set TAVILY_API_KEY to enable web search."}
    else
      do_search(query, api_key, opts)
    end
  end

  defp do_search(query, api_key, opts) do
    api_base = opts[:api_base] || @default_api_base
    max_results = opts[:max_results] || 5

    request =
      [
        url: api_base,
        headers: [{"authorization", "Bearer #{api_key}"}],
        json: request_body(query, max_results, opts)
      ] ++ request_options(opts)

    case Req.post(request) do
      {:ok, %Req.Response{status: 200, body: body}} when is_map(body) ->
        {:ok,
         %{
           answer: Map.get(body, "answer"),
           query: Map.get(body, "query", query),
           results:
             Enum.map(Map.get(body, "results", []), fn result ->
               %{
                 title: Map.get(result, "title"),
                 url: Map.get(result, "url"),
                 content: Map.get(result, "content"),
                 score: Map.get(result, "score")
               }
             end)
         }}

      {:ok, %Req.Response{status: status, body: body}} ->
        {:error, {:http_error, status, inspect(body)}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp request_body(query, max_results, opts) do
    %{
      query: query,
      topic: opts[:topic] || "general",
      search_depth: opts[:search_depth] || "basic",
      include_answer: opts[:include_answer] || true,
      include_raw_content: false,
      max_results: max_results
    }
    |> maybe_put(:include_domains, opts[:include_domains])
    |> maybe_put(:exclude_domains, opts[:exclude_domains])
    |> maybe_put(:time_range, opts[:time_range])
  end

  defp request_options(opts) do
    Keyword.merge([receive_timeout: 30_000], opts[:request_options] || [])
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, _key, []), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp blank?(value), do: value in [nil, ""]
end
