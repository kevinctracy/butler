defmodule Butler do
  @moduledoc """
  Butler is a provider-flexible assistant runtime for Elixir applications.

  Host applications provide messages, tool definitions, and any scoped
  context Butler should use during orchestration.
  """

  alias Butler.Chat
  alias Butler.Providers

  defdelegate chat(messages, opts \\ []), to: Chat
  defdelegate extract_intent(messages, opts \\ []), to: Chat
  defdelegate available_providers(opts \\ []), to: Providers
  defdelegate resolved_provider(opts \\ []), to: Providers
end
