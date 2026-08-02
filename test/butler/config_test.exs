defmodule Butler.ConfigTest do
  use ExUnit.Case, async: false

  alias Butler.Config

  @butler_env_vars ~w(
    BUTLER_PROVIDER
    BUTLER_MODEL
    BUTLER_API_BASE
    BUTLER_FALLBACK_PROVIDERS
    BUTLER_ALLOW_INTERNAL_FALLBACK
    BUTLER_WEB_SEARCH_ADAPTER
    BUTLER_WEB_SEARCH_MAX_RESULTS
    BUTLER_WEB_SEARCH_TOPIC
    BUTLER_WEB_SEARCH_DEPTH
    BUTLER_WEB_SEARCH_INCLUDE_DOMAINS
    BUTLER_WEB_SEARCH_EXCLUDE_DOMAINS
    BUTLER_WEB_SEARCH_TIME_RANGE
    BUTLER_UNKNOWN_TEST_VAR
  )

  setup do
    original_env =
      Map.new(@butler_env_vars, fn key ->
        {key, System.get_env(key)}
      end)

    on_exit(fn ->
      Enum.each(original_env, fn
        {key, nil} -> System.delete_env(key)
        {key, value} -> System.put_env(key, value)
      end)
    end)

    Enum.each(@butler_env_vars, &System.delete_env/1)

    :ok
  end

  test "validates documented web search environment variables" do
    System.put_env("BUTLER_WEB_SEARCH_ADAPTER", "tavily")
    System.put_env("BUTLER_WEB_SEARCH_MAX_RESULTS", "5")
    System.put_env("BUTLER_WEB_SEARCH_TOPIC", "general")
    System.put_env("BUTLER_WEB_SEARCH_DEPTH", "basic")
    System.put_env("BUTLER_WEB_SEARCH_INCLUDE_DOMAINS", "example.com")
    System.put_env("BUTLER_WEB_SEARCH_EXCLUDE_DOMAINS", "blocked.example")
    System.put_env("BUTLER_WEB_SEARCH_TIME_RANGE", "week")

    assert Config.validate!() == :ok
  end

  test "rejects unknown Butler environment variables" do
    System.put_env("BUTLER_UNKNOWN_TEST_VAR", "oops")

    assert_raise ArgumentError, ~r/Unknown Butler environment variable/, fn ->
      Config.validate!()
    end
  end
end
