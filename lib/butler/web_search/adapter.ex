defmodule Butler.WebSearch.Adapter do
  @moduledoc """
  Behaviour for Butler web search adapters.
  """

  @callback search(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
end
