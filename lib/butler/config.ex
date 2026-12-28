defmodule Butler.Config do
  @moduledoc false

  alias Butler.Providers.HTTPHelpers

  @default_provider :internal
  @shared_option_keys [
    :api_key,
    :api_base,
    :model,
    :headers,
    :request_options,
    :tool_calling
  ]

  def from_opts(opts) when is_list(opts) do
    allow_internal_fallback = parse_boolean(opts[:allow_internal_fallback], true)

    preferred_provider =
      present(opts[:provider]) ||
        default_provider(allow_internal_fallback)

    model_override = present(opts[:model])
    api_base_override = present(opts[:api_base])

    %{
      preferred_provider: preferred_provider,
      allow_internal_fallback: allow_internal_fallback,
      fallback_providers: opts[:fallback_providers] || [],
      model_override: model_override,
      api_base_override: api_base_override,
      provider_options: Keyword.get(opts, :provider_options, []),
      providers: normalize_provider_config(Keyword.get(opts, :providers, []))
    }
  end

  def provider_settings(config, provider_definition, opts \\ []) do
    provider = provider_definition.id
    active? = Keyword.get(opts, :active?, provider == opts[:preferred_provider])

    provider_options =
      if active? do
        provider_options(config.provider_options, provider)
      else
        config.provider_options
        |> drop_shared_provider_options()
        |> provider_options(provider)
      end

    %{
      provider: provider,
      model:
        resolved_model(
          provider_definition,
          provider_options,
          config.model_override,
          active?
        ),
      api_base:
        resolved_api_base(
          provider_definition,
          provider_options,
          config.api_base_override,
          active?
        ),
      api_key: resolved_api_key(provider_definition, provider_options),
      headers: resolved_headers(provider_definition, provider_options),
      request_options: resolved_request_options(provider_definition, provider_options),
      tool_calling:
        provider_options[:tool_calling] || provider_definition[:tool_calling] || :text,
      options: provider_options
    }
  end

  def provider_options(all_options, provider) when is_list(all_options) and is_atom(provider) do
    direct_options =
      if Keyword.keyword?(all_options) do
        Keyword.take(all_options, @shared_option_keys)
      else
        []
      end

    nested_options =
      case Keyword.get(all_options, provider) do
        options when is_list(options) -> options
        options when is_map(options) -> Enum.into(options, [])
        _other -> []
      end

    Keyword.merge(direct_options, nested_options)
  end

  def provider_options(_all_options, _provider), do: []

  @doc """
  Removes options that are not nested under a provider id.

  Those describe the provider chosen by the caller, so they must not follow the
  request to a different one.
  """
  def drop_shared_provider_options(all_options) do
    if Keyword.keyword?(all_options) do
      Keyword.drop(all_options, @shared_option_keys)
    else
      all_options
    end
  end

  defp default_provider(true), do: @default_provider
  defp default_provider(false), do: nil

  defp present(value) when value in [nil, ""], do: nil

  defp present(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp present(value), do: value

  defp parse_boolean(nil, default), do: default
  defp parse_boolean(value, _default) when value in [true, false], do: value

  defp parse_boolean(value, default) when is_binary(value) do
    case String.downcase(String.trim(value)) do
      "true" -> true
      "1" -> true
      "yes" -> true
      "false" -> false
      "0" -> false
      "no" -> false
      _other -> default
    end
  end

  defp parse_boolean(_value, default), do: default

  defp resolved_model(provider_definition, provider_options, override, true) do
    override || provider_options[:model] || provider_definition.default_model
  end

  defp resolved_model(provider_definition, provider_options, _override, false) do
    provider_options[:model] || provider_definition.default_model
  end

  defp resolved_api_base(provider_definition, provider_options, override, true) do
    override || provider_options[:api_base] || provider_definition.api_base
  end

  defp resolved_api_base(provider_definition, provider_options, _override, false) do
    provider_options[:api_base] || provider_definition.api_base
  end

  defp resolved_api_key(provider_definition, provider_options) do
    provider_options[:api_key] ||
      provider_definition.api_key ||
      env_api_key(provider_definition)
  end

  defp resolved_headers(provider_definition, provider_options) do
    HTTPHelpers.merge_headers(provider_definition.headers || [], provider_options[:headers] || [])
  end

  defp resolved_request_options(provider_definition, provider_options) do
    definition_options = provider_definition.request_options || []
    override_options = provider_options[:request_options] || []

    Keyword.merge(definition_options, override_options)
  end

  defp env_api_key(%{api_key_env: nil}), do: nil
  defp env_api_key(%{api_key_env: env_name}), do: System.get_env(env_name)

  defp normalize_provider_config(config) when is_map(config),
    do: normalize_provider_config(Enum.into(config, []))

  defp normalize_provider_config(config) when is_list(config) do
    Enum.reduce(config, %{}, fn
      {provider, options}, acc when is_list(options) or is_map(options) ->
        Map.put(acc, normalize_provider_id(provider), Enum.into(options, []))

      {provider, adapter}, acc when is_atom(adapter) ->
        Map.put(acc, normalize_provider_id(provider), adapter: adapter)

      _entry, acc ->
        acc
    end)
  end

  defp normalize_provider_config(_config), do: %{}

  defp normalize_provider_id(provider) when is_atom(provider), do: provider

  defp normalize_provider_id(provider) when is_binary(provider) do
    # String.to_atom is intentional: provider names come from app config (not
    # user HTTP input) and are sanitized to [a-z0-9_]+ before conversion, so
    # the atom table impact is bounded and controlled by the app operator.
    provider
    |> String.trim()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/u, "_")
    |> String.to_atom()
  end
end
