defmodule Butler.Providers do
  @moduledoc """
  Provider registry and resolution for Butler.

  Butler supports built-in providers plus host-defined provider entries.
  That keeps the runtime generic while letting applications add vendors
  and models with configuration instead of hardcoded branches.
  """

  alias Butler.Config
  alias Butler.Providers.Anthropic
  alias Butler.Providers.Internal
  alias Butler.Providers.OpenAI
  alias Butler.Providers.OpenAICompatible
  alias Butler.Providers.Provider

  @builtin_registry %{
    anthropic: %{
      id: :anthropic,
      adapter: Anthropic,
      name: "Anthropic",
      default_model: "claude-sonnet-5-6",
      api_base: nil,
      api_key: nil,
      api_key_env: "ANTHROPIC_API_KEY",
      requires_api_key: true,
      requires_model: true,
      headers: [],
      request_options: [],
      tool_calling: :native
    },
    internal: %{
      id: :internal,
      adapter: Internal,
      name: "Internal",
      default_model: "butler-internal-v1",
      api_base: nil,
      api_key: nil,
      api_key_env: nil,
      requires_api_key: false,
      requires_model: false,
      headers: [],
      request_options: [],
      tool_calling: :text
    },
    openai: %{
      id: :openai,
      adapter: OpenAI,
      name: "OpenAI",
      default_model: "gpt-5.4-mini",
      api_base: "https://api.openai.com/v1",
      api_key: nil,
      api_key_env: "OPENAI_API_KEY",
      requires_api_key: true,
      requires_model: true,
      headers: [],
      request_options: [],
      tool_calling: :native
    },
    openrouter: %{
      id: :openrouter,
      adapter: OpenAICompatible,
      name: "OpenRouter",
      default_model: nil,
      api_base: "https://openrouter.ai/api/v1",
      api_key: nil,
      api_key_env: "OPENROUTER_API_KEY",
      requires_api_key: true,
      requires_model: true,
      headers: [],
      request_options: [],
      tool_calling: :native
    },
    groq: %{
      id: :groq,
      adapter: OpenAICompatible,
      name: "Groq",
      default_model: nil,
      api_base: "https://api.groq.com/openai/v1",
      api_key: nil,
      api_key_env: "GROQ_API_KEY",
      requires_api_key: true,
      requires_model: true,
      headers: [],
      request_options: [],
      tool_calling: :native
    },
    xai: %{
      id: :xai,
      adapter: OpenAICompatible,
      name: "xAI",
      default_model: nil,
      api_base: "https://api.x.ai/v1",
      api_key: nil,
      api_key_env: "XAI_API_KEY",
      requires_api_key: true,
      requires_model: true,
      headers: [],
      request_options: [],
      tool_calling: :native
    },
    together: %{
      id: :together,
      adapter: OpenAICompatible,
      name: "Together",
      default_model: nil,
      api_base: "https://api.together.xyz/v1",
      api_key: nil,
      api_key_env: "TOGETHER_API_KEY",
      requires_api_key: true,
      requires_model: true,
      headers: [],
      request_options: [],
      tool_calling: :native
    },
    fireworks: %{
      id: :fireworks,
      adapter: OpenAICompatible,
      name: "Fireworks",
      default_model: nil,
      api_base: "https://api.fireworks.ai/inference/v1",
      api_key: nil,
      api_key_env: "FIREWORKS_API_KEY",
      requires_api_key: true,
      requires_model: true,
      headers: [],
      request_options: [],
      tool_calling: :native
    },
    deepinfra: %{
      id: :deepinfra,
      adapter: OpenAICompatible,
      name: "DeepInfra",
      default_model: nil,
      api_base: "https://api.deepinfra.com/v1/openai",
      api_key: nil,
      api_key_env: "DEEPINFRA_API_KEY",
      requires_api_key: true,
      requires_model: true,
      headers: [],
      request_options: [],
      tool_calling: :native
    }
  }

  def available_providers(opts \\ []) do
    registry = registry(opts)
    config = Config.from_opts(opts)
    active_id = resolved_provider(opts).id

    registry
    |> Enum.map(fn {_id, definition} ->
      provider_summary(definition, active_id, config, registry)
    end)
  end

  def preferred_provider(opts \\ []) do
    opts
    |> resolved_provider()
    |> Map.fetch!(:id)
  end

  def current_provider(opts \\ []), do: resolved_provider(opts).id
  def current_model(opts \\ []), do: resolved_provider(opts).model
  def current_api_base(opts \\ []), do: resolved_provider(opts).api_base

  def preferred_summary(opts \\ []) do
    registry = registry(opts)
    config = Config.from_opts(opts)
    preferred_id = normalize_provider(config.preferred_provider, registry)

    case preferred_id do
      nil ->
        unavailable_provider_summary(config)

      _provider ->
        definition = provider_definition!(preferred_id, registry)
        provider_summary(definition, resolved_provider(opts).id, config, registry)
    end
  end

  def resolved_provider(opts \\ []) do
    registry = registry(opts)
    config = Config.from_opts(opts)
    preferred_id = normalize_provider(config.preferred_provider, registry)

    case preferred_id do
      nil ->
        unavailable_provider_summary(config)

      _provider ->
        summary =
          provider_summary(
            provider_definition!(preferred_id, registry),
            preferred_id,
            config,
            registry
          )

        if summary.ready? or preferred_id == :internal or not config.allow_internal_fallback do
          summary
        else
          fallback =
            provider_summary(
              provider_definition!(:internal, registry),
              :internal,
              config,
              registry
            )

          Map.put(
            fallback,
            :warning,
            "#{summary.name} is not ready yet, so Butler is using the internal provider instead."
          )
        end
    end
  end

  def resolve_provider(provider, opts \\ []) do
    registry = registry(opts)
    config = Config.from_opts(Keyword.put(opts, :provider, provider))
    provider_id = normalize_provider(provider, registry)

    case provider_id do
      nil ->
        unavailable_provider_summary(config)

      _provider ->
        summary =
          provider_summary(
            provider_definition!(provider_id, registry),
            provider_id,
            config,
            registry
          )

        if summary.ready? or summary.id == :internal or not config.allow_internal_fallback do
          summary
        else
          fallback =
            provider_summary(
              provider_definition!(:internal, registry),
              :internal,
              config,
              registry
            )

          Map.put(
            fallback,
            :warning,
            "#{summary.name} is not ready yet, so Butler is using the internal provider instead."
          )
        end
    end
  end

  def fetch_adapter!(provider, opts \\ []) do
    registry = registry(opts)
    provider_id = normalize_provider(provider, registry)

    provider_definition!(provider_id, registry)
    |> Map.fetch!(:adapter)
  end

  def adapter?(module) do
    Provider in (module.module_info(:attributes)[:behaviour] || [])
  rescue
    _ -> false
  end

  def provider_settings(provider, opts \\ []) do
    registry = registry(opts)
    config = Config.from_opts(opts)
    provider_id = normalize_provider(provider, registry)
    definition = provider_definition!(provider_id, registry)
    preferred_id = normalize_provider(config.preferred_provider, registry)

    Config.provider_settings(config, definition, active?: provider_id == preferred_id)
  end

  def provider_status(provider, opts \\ []) do
    registry = registry(opts)
    provider_id = normalize_provider(provider, registry)
    definition = provider_definition!(provider_id, registry)
    settings = provider_settings(provider_id, opts)

    adapter_status(definition, settings)
  end

  def registry(opts \\ []) do
    config = Config.from_opts(opts)

    Enum.reduce(config.providers, @builtin_registry, fn {provider, options}, acc ->
      provider_id = normalize_config_provider(provider)
      base_definition = Map.get(acc, provider_id, %{id: provider_id})
      Map.put(acc, provider_id, build_definition(provider_id, options, base_definition))
    end)
  end

  defp provider_summary(definition, active_id, config, registry) do
    settings =
      Config.provider_settings(
        config,
        definition,
        active?: definition.id == normalize_provider(config.preferred_provider, registry)
      )

    status = adapter_status(definition, settings)
    capabilities = capabilities(definition)

    %{
      id: definition.id,
      adapter: definition.adapter,
      name: definition.name,
      requires_api_key: definition.requires_api_key,
      requires_model: definition.requires_model,
      capabilities: capabilities,
      tool_calling: tool_calling(settings, capabilities),
      model: settings.model,
      api_base: settings.api_base,
      ready?: status.ready?,
      ready: status.ready?,
      status: status,
      active?: definition.id == active_id,
      preferred?: definition.id == normalize_provider(config.preferred_provider, registry),
      warning: nil
    }
  end

  defp unavailable_provider_summary(config) do
    %{
      id: nil,
      adapter: nil,
      name: "No AI Provider",
      requires_api_key: false,
      requires_model: false,
      capabilities: %{tools: false, streaming: false, reasoning: false},
      tool_calling: :text,
      model: config.model_override,
      api_base: config.api_base_override,
      ready?: false,
      ready: false,
      status: %{
        code: :no_provider_selected,
        message: "No AI provider is configured for Butler.",
        ready?: false
      },
      active?: false,
      preferred?: false,
      warning: nil
    }
  end

  defp build_definition(provider, options, base_definition) do
    options = Enum.into(options, [])

    %{
      id: provider,
      adapter: options[:adapter] || base_definition[:adapter] || OpenAICompatible,
      name:
        options[:name] || options[:display_name] || base_definition[:name] || humanize(provider),
      default_model: Keyword.get(options, :default_model, base_definition[:default_model]),
      api_base: Keyword.get(options, :api_base, base_definition[:api_base]),
      api_key: Keyword.get(options, :api_key, base_definition[:api_key]),
      api_key_env: Keyword.get(options, :api_key_env, base_definition[:api_key_env]),
      requires_api_key:
        Keyword.get(options, :requires_api_key, Map.get(base_definition, :requires_api_key, true)),
      requires_model:
        Keyword.get(options, :requires_model, Map.get(base_definition, :requires_model, true)),
      headers: Keyword.get(options, :headers, base_definition[:headers] || []),
      request_options:
        Keyword.get(options, :request_options, base_definition[:request_options] || []),
      tool_calling: Keyword.get(options, :tool_calling, base_definition[:tool_calling] || :text)
    }
  end

  # Native tool calling needs both an adapter that supports it and a provider that
  # is set to use it, because some models behind a compatible API do not.
  defp tool_calling(%{tool_calling: mode}, %{native_tools: true})
       when mode in [:native, "native"],
       do: :native

  defp tool_calling(_settings, _capabilities), do: :text

  defp capabilities(definition) do
    if adapter?(definition.adapter) do
      definition.adapter.capabilities()
    else
      %{tools: false, streaming: false, reasoning: false}
    end
  end

  defp adapter_status(definition, settings) do
    if function_exported?(definition.adapter, :status, 2) do
      definition.adapter.status(settings, definition)
    else
      generic_status(definition, settings)
    end
  end

  defp generic_status(definition, settings) do
    cond do
      not definition.requires_model and not definition.requires_api_key ->
        %{code: :ready, message: "#{definition.name} is available.", ready?: true}

      definition.requires_api_key and blank?(settings.api_key) ->
        %{
          code: :missing_api_key,
          message: missing_api_key_message(definition),
          ready?: false
        }

      definition.requires_model and blank?(settings.model) ->
        %{
          code: :missing_model,
          message: "Set a model for #{definition.name} to enable it.",
          ready?: false
        }

      true ->
        %{code: :ready, message: "#{definition.name} is configured.", ready?: true}
    end
  end

  defp missing_api_key_message(%{api_key_env: nil, name: name}) do
    "Set an API key for #{name} to enable it."
  end

  defp missing_api_key_message(%{api_key_env: env_name, name: name}) do
    "Set #{env_name} to enable #{name}."
  end

  defp provider_definition!(provider, registry), do: Map.fetch!(registry, provider)

  defp normalize_provider(nil, _registry), do: nil

  defp normalize_provider(provider, registry) when is_atom(provider) do
    if Map.has_key?(registry, provider), do: provider, else: nil
  end

  defp normalize_provider(provider, registry) when is_binary(provider) do
    normalized =
      provider
      |> String.trim()
      |> String.downcase()

    Enum.find_value(Map.keys(registry), nil, fn candidate ->
      if to_string(candidate) == normalized, do: candidate, else: nil
    end)
  end

  defp normalize_provider(_provider, _registry), do: nil

  defp normalize_config_provider(provider) when is_atom(provider), do: provider

  defp normalize_config_provider(provider) when is_binary(provider) do
    # String.to_atom is intentional: provider names come from app config (not
    # user HTTP input) and are sanitized to [a-z0-9_]+ before conversion, so
    # the atom table impact is bounded and controlled by the app operator.
    provider
    |> String.trim()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/u, "_")
    |> String.to_atom()
  end

  defp normalize_config_provider(provider), do: provider

  defp humanize(provider) do
    provider
    |> to_string()
    |> String.replace("_", " ")
    |> String.split()
    |> Enum.map_join(" ", &String.capitalize/1)
  end

  defp blank?(value), do: value in [nil, ""]
end
