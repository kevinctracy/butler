defmodule Butler.WebSearchTest do
  use ExUnit.Case, async: false

  alias Butler.WebSearch

  @env_var "BUTLER_WEB_SEARCH_MAX_RESULTS"

  setup do
    original = System.get_env(@env_var)

    on_exit(fn ->
      if original, do: System.put_env(@env_var, original), else: System.delete_env(@env_var)
    end)

    System.delete_env(@env_var)
  end

  test "reads max_results from the environment" do
    System.put_env(@env_var, "8")

    assert WebSearch.config().max_results == 8
  end

  test "prefers an explicit max_results over the environment" do
    System.put_env(@env_var, "8")

    assert WebSearch.config(max_results: 2).max_results == 2
  end

  test "falls back to the default when the environment value is not an integer" do
    System.put_env(@env_var, "lots")

    assert WebSearch.config().max_results == 5
  end
end
