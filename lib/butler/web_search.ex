defmodule Butler.WebSearch do
  @moduledoc """
  Shared web search capability for Butler-powered chatbots.

  Host applications opt into exposing the built-in `web_search` tool, while
  this module centralizes adapter selection and runtime configuration.
  """

  alias Butler.WebSearch.Tavily

  @default_max_results 5

  def configured?(opts \\ []) do
    case resolved_config(opts) do
      %{adapter: adapter, api_key: api_key} when not is_nil(adapter) and not is_nil(api_key) ->
        true

      _config ->
        false
    end
  end

  def search(query, opts \\ []) when is_binary(query) do
    trimmed = String.trim(query)
    config = resolved_config(opts)

    cond do
      trimmed == "" ->
        {:error, :missing_query}

      is_nil(config.adapter) ->
        {:error, :web_search_not_configured}

      is_nil(config.api_key) ->
        {:error, :missing_api_key}

      true ->
        config.adapter.search(trimmed, config)
    end
  end

  def config(opts \\ []) do
    resolved_config(opts)
  end

  defp resolved_config(opts) do
    app_config =
      Application.get_env(:butler, Butler, [])
      |> Keyword.get(:web_search, [])

    config = Keyword.merge(app_config, opts)
    adapter = config[:adapter] || adapter_from_env(System.get_env("BUTLER_WEB_SEARCH_ADAPTER"))

    %{
      adapter: adapter,
      api_key: config[:api_key] || env_api_key(adapter),
      api_base: config[:api_base],
      max_results:
        config[:max_results] || env_integer("BUTLER_WEB_SEARCH_MAX_RESULTS") ||
          @default_max_results,
      topic: config[:topic] || System.get_env("BUTLER_WEB_SEARCH_TOPIC"),
      search_depth: config[:search_depth] || System.get_env("BUTLER_WEB_SEARCH_DEPTH"),
      include_domains:
        config[:include_domains] || split_csv(System.get_env("BUTLER_WEB_SEARCH_INCLUDE_DOMAINS")),
      exclude_domains:
        config[:exclude_domains] || split_csv(System.get_env("BUTLER_WEB_SEARCH_EXCLUDE_DOMAINS")),
      time_range: config[:time_range] || System.get_env("BUTLER_WEB_SEARCH_TIME_RANGE"),
      request_options: config[:request_options] || []
    }
  end

  defp adapter_from_env(nil), do: nil
  defp adapter_from_env(""), do: nil
  defp adapter_from_env("tavily"), do: Tavily
  defp adapter_from_env("TAVILY"), do: Tavily
  defp adapter_from_env(_other), do: nil

  defp env_api_key(Tavily), do: System.get_env("TAVILY_API_KEY")
  defp env_api_key(_adapter), do: nil

  defp split_csv(nil), do: nil
  defp split_csv(""), do: nil

  defp split_csv(value) do
    value
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp env_integer(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {integer, ""} -> integer
      _other -> nil
    end
  end

  defp env_integer(_value), do: nil
end
