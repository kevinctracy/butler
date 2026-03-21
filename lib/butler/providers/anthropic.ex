defmodule Butler.Providers.Anthropic do
  @behaviour Butler.Providers.Provider

  @impl true
  def display_name, do: "Anthropic"

  @impl true
  def capabilities do
    %{tools: true, streaming: true, reasoning: true}
  end

  @impl true
  def chat(_messages, _context), do: {:error, :not_implemented}
end
