defmodule Butler.ProvidersTest do
  use ExUnit.Case, async: true

  alias Butler.Providers
  alias Butler.Providers.Internal
  alias Butler.Providers.OpenAICompatible

  test "current provider defaults to internal runtime" do
    assert Providers.current_provider() == :internal
    assert Providers.current_model() == "butler-internal-v1"
    assert Providers.fetch_adapter!(:internal) == Internal
  end

  test "available providers expose adapter metadata" do
    providers = Providers.available_providers()

    assert Enum.any?(providers, &(&1.id == :openai and &1.name == "OpenAI"))
    assert Enum.any?(providers, &(&1.id == :openrouter and &1.name == "OpenRouter"))
    assert Enum.any?(providers, &(&1.id == :xai and &1.capabilities.reasoning))

    assert Enum.any?(
             providers,
             &(&1.id == :internal and &1.capabilities.reasoning and &1.active?)
           )
  end

  test "falls back to internal when openai is selected without an api key" do
    resolved = Providers.resolved_provider(provider: :openai)

    assert resolved.id == :internal
    assert resolved.warning =~ "OpenAI is not ready yet"
  end

  test "can disable automatic internal fallback for unready providers" do
    resolved =
      Providers.resolved_provider(
        provider: :openai,
        allow_internal_fallback: false
      )

    assert resolved.id == :openai
    refute resolved.ready?
    assert resolved.status.code == :missing_api_key
  end

  test "does not invent the internal provider when internal fallback is disabled" do
    resolved = Providers.resolved_provider(allow_internal_fallback: false, provider: nil)

    assert resolved.id == nil
    refute resolved.ready?
    assert resolved.status.code == :no_provider_selected
  end

  test "keeps openai selected when explicit credentials are provided" do
    resolved =
      Providers.resolved_provider(
        provider: :openai,
        model: "gpt-5.4-mini",
        provider_options: [api_key: "test-key"]
      )

    assert resolved.id == :openai
    assert resolved.ready?
    assert resolved.model == "gpt-5.4-mini"
  end

  test "accepts custom provider definitions with nested provider options" do
    resolved =
      Providers.resolved_provider(
        provider: :schoolgpu,
        providers: [
          schoolgpu: [
            name: "School GPU",
            adapter: OpenAICompatible,
            api_base: "http://localhost:8080/v1",
            default_model: "meta-llama/3.1-8b-instruct",
            api_key_env: "SCHOOLGPU_API_KEY"
          ]
        ],
        provider_options: [schoolgpu: [api_key: "local-key"]]
      )

    assert resolved.id == :schoolgpu
    assert resolved.name == "School GPU"
    assert resolved.model == "meta-llama/3.1-8b-instruct"
    assert resolved.api_base == "http://localhost:8080/v1"
    assert resolved.ready?
    assert resolved.adapter == OpenAICompatible
  end

  test "custom openai-compatible providers can be ready without an api key" do
    resolved =
      Providers.resolved_provider(
        provider: :local_ollama,
        providers: [
          local_ollama: [
            name: "Local Ollama",
            adapter: OpenAICompatible,
            api_base: "http://127.0.0.1:11434/v1",
            default_model: "llama3.2:1b",
            requires_api_key: false
          ]
        ]
      )

    assert resolved.id == :local_ollama
    assert resolved.ready?
    assert resolved.model == "llama3.2:1b"
  end

  test "ignores blank top-level env overrides when nested provider options supply the model" do
    original_model = System.get_env("BUTLER_MODEL")
    original_provider = System.get_env("BUTLER_PROVIDER")

    on_exit(fn ->
      restore_env("BUTLER_MODEL", original_model)
      restore_env("BUTLER_PROVIDER", original_provider)
    end)

    System.put_env("BUTLER_MODEL", "")
    System.put_env("BUTLER_PROVIDER", "")

    resolved =
      Providers.resolved_provider(
        provider: :xai,
        provider_options: [xai: [api_key: "test-key", model: "grok-4-1-fast"]]
      )

    assert resolved.id == :xai
    assert resolved.ready?
    assert resolved.model == "grok-4-1-fast"
  end

  defp restore_env(key, nil), do: System.delete_env(key)
  defp restore_env(key, value), do: System.put_env(key, value)
end
