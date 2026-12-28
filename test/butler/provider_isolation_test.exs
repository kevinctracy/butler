defmodule Butler.ProviderIsolationTest do
  use ExUnit.Case, async: true

  alias Butler.Chat
  alias Butler.Providers

  defmodule RecordingProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Recording"

    @impl true
    def capabilities, do: %{tools: false, streaming: false, reasoning: false}

    @impl true
    def chat(_messages, %{provider: provider, provider_settings: settings} = context) do
      send(self(), {:called, provider.id, provider.model, settings})

      if provider.id in context.failing do
        {:error, :timeout}
      else
        {:ok, %{content: ~s({"intent": "unknown", "assistant_message": "ok"})}}
      end
    end
  end

  @messages [%{role: :user, content: "Hi"}]

  @shared [
    provider: :primary,
    model: "primary-model",
    api_base: "https://primary.example",
    providers: [
      primary: [adapter: RecordingProvider],
      backup: [adapter: RecordingProvider]
    ],
    provider_options: [
      api_key: "primary-key",
      headers: [{"x-org", "primary"}],
      request_options: [receive_timeout: 1],
      backup: [api_key: "backup-key", model: "backup-model"]
    ]
  ]

  test "a fallback provider gets only its own settings" do
    opts = @shared ++ [fallback_providers: [:backup], context: %{failing: [:primary]}]

    assert {:ok, %{provider: :backup, model: "backup-model"}} = Chat.chat(@messages, opts)

    assert_received {:called, :primary, "primary-model", primary}
    assert primary.api_key == "primary-key"
    assert primary.api_base == "https://primary.example"

    assert_received {:called, :backup, "backup-model", backup}
    assert backup.model == "backup-model"
    assert backup.api_key == "backup-key"
    assert backup.api_base == nil
    assert backup.headers == []
    assert backup.request_options == []
  end

  test "a fallback without its own key is skipped rather than given the primary's" do
    opts =
      @shared
      |> Keyword.put(:provider_options, api_key: "primary-key", backup: [model: "backup-model"])
      |> Keyword.merge(
        fallback_providers: [:backup],
        allow_internal_fallback: false,
        context: %{failing: [:primary]}
      )

    # The reason the primary failed, not that the fallback was never set up.
    assert {:error, :timeout} = Chat.chat(@messages, opts)
    refute_received {:called, :backup, _model, _settings}
  end

  test "an extract provider does not inherit the chat provider's model or key" do
    opts = @shared ++ [extract_provider: :backup, context: %{failing: []}]

    assert {:ok, %{provider: :backup}} = Chat.extract_intent(@messages, opts)

    assert_received {:called, :backup, "backup-model", settings}
    assert settings.api_key == "backup-key"
  end

  test "an extract stage on the same provider keeps the shared settings" do
    opts = @shared ++ [extract_provider: "Primary", context: %{failing: []}]

    assert {:ok, %{provider: :primary}} = Chat.extract_intent(@messages, opts)

    assert_received {:called, :primary, "primary-model", %{api_key: "primary-key"}}
  end

  test "an extract model applies to the extract provider" do
    opts =
      @shared ++ [extract_provider: :backup, extract_model: "small", context: %{failing: []}]

    assert {:ok, %{model: "small"}} = Chat.extract_intent(@messages, opts)
  end

  test "a shared key does not make other providers look ready" do
    providers =
      Providers.available_providers(
        provider: :openai,
        provider_options: [api_key: "openai-key", groq: [model: "a-model"]]
      )

    assert Enum.find(providers, &(&1.id == :openai)).ready?
    assert Providers.provider_settings(:groq, provider_options: [api_key: "k"]).api_key != "k"
  end
end
