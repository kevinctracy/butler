defmodule Butler.Providers.XAI do
  @moduledoc """
  Placeholder xAI-specific adapter.

  The built-in `:xai` provider currently uses `Butler.Providers.OpenAICompatible`.
  This module is not wired into the default provider registry yet.
  """

  @behaviour Butler.Providers.Provider

  @impl true
  def display_name, do: "xAI"

  @impl true
  def capabilities do
    %{tools: true, streaming: true, reasoning: true}
  end

  @impl true
  def chat(_messages, _context), do: {:error, :not_implemented}
end
