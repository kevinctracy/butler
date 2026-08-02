defmodule Butler.Config do
  @moduledoc false

  @default_provider :internal

  @known_env_vars ~w(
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
  )

  @doc """
  Validates Butler's environment configuration at startup.

  Call this from your application's `start/2` callback to catch misconfigured
  environment variables before the first chat request. Returns `:ok` on success
  or raises `ArgumentError` with a descriptive message.

  Checks for:
  - Unrecognized `BUTLER_*` environment variables (likely typos)
  - `BUTLER_ALLOW_INTERNAL_FALLBACK` set to an unrecognized value
  """
  def validate!(opts \\ []) do
    check_unknown_butler_env_vars()
    check_boolean_env_var("BUTLER_ALLOW_INTERNAL_FALLBACK")
    _ = from_opts(opts)
    :ok
  end

  defp check_unknown_butler_env_vars do
    System.get_env()
    |> Enum.filter(fn {key, _val} -> String.starts_with?(key, "BUTLER_") end)
    |> Enum.reject(fn {key, _val} -> key in @known_env_vars end)
    |> case do
      [] ->
        :ok

      unknowns ->
        names = Enum.map_join(unknowns, ", ", fn {key, _} -> key end)

        raise ArgumentError,
              "Unknown Butler environment variable(s): #{names}. " <>
                "Known variables: #{Enum.join(@known_env_vars, ", ")}. " <>
                "Check for typos."
    end
  end

  defp check_boolean_env_var(name) do
    case System.get_env(name) do
      nil ->
        :ok

      value ->
        downcased = value |> String.trim() |> String.downcase()

        if downcased in ["true", "false", "1", "0", "yes", "no", ""] do
          :ok
        else
          raise ArgumentError,
                "#{name} has unrecognized value #{inspect(value)}. " <>
                  "Expected one of: true, false, 1, 0, yes, no."
        end
    end
  end

  def from_opts(opts) when is_list(opts) do
    app_config = Application.get_env(:butler, Butler, [])

    allow_internal_fallback =
      parse_boolean(
        bool_override(opts, app_config),
        true
      )

    preferred_provider =
      present(opts[:provider]) ||
        present(app_config[:provider]) ||
        present(System.get_env("BUTLER_PROVIDER")) ||
        default_provider(allow_internal_fallback)

    model_override =
      present(opts[:model]) ||
        present(app_config[:model]) ||
        present(System.get_env("BUTLER_MODEL"))

    api_base_override =
      present(opts[:api_base]) ||
        present(app_config[:api_base]) ||
        present(System.get_env("BUTLER_API_BASE"))

    %{
      preferred_provider: preferred_provider,
      allow_internal_fallback: allow_internal_fallback,
      fallback_providers:
        opts[:fallback_providers] ||
          app_config[:fallback_providers] ||
          parse_fallback_providers(System.get_env("BUTLER_FALLBACK_PROVIDERS")),
      model_override: model_override,
      api_base_override: api_base_override,
      provider_options:
        Keyword.merge(
          Keyword.get(app_config, :provider_options, []),
          Keyword.get(opts, :provider_options, [])
        ),
      providers:
        app_config
        |> Keyword.get(:providers, [])
        |> merge_provider_overrides(Keyword.get(opts, :providers, [])),
      app_config: app_config
    }
  end

  def provider_settings(config, provider_definition, opts \\ []) do
    provider = provider_definition.id
    active? = Keyword.get(opts, :active?, provider == opts[:preferred_provider])
    provider_options = provider_options(config.provider_options, provider)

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
      api_key: resolved_api_key(provider_definition, provider_options, config.app_config),
      headers: resolved_headers(provider_definition, provider_options),
      request_options: resolved_request_options(provider_definition, provider_options),
      options: provider_options
    }
  end

  def provider_options(all_options, provider) when is_list(all_options) and is_atom(provider) do
    direct_options =
      if Keyword.keyword?(all_options) do
        Keyword.take(all_options, [:api_key, :api_base, :model, :headers, :request_options])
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

  defp bool_override(opts, app_config) do
    cond do
      Keyword.has_key?(opts, :allow_internal_fallback) ->
        opts[:allow_internal_fallback]

      Keyword.has_key?(app_config, :allow_internal_fallback) ->
        app_config[:allow_internal_fallback]

      true ->
        present(System.get_env("BUTLER_ALLOW_INTERNAL_FALLBACK"))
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

  defp resolved_api_key(provider_definition, provider_options, app_config) do
    provider_options[:api_key] ||
      provider_definition.api_key ||
      legacy_api_key(provider_definition.id, app_config) ||
      env_api_key(provider_definition)
  end

  defp resolved_headers(provider_definition, provider_options) do
    Keyword.merge(provider_definition.headers || [], provider_options[:headers] || [])
  end

  defp resolved_request_options(provider_definition, provider_options) do
    definition_options = provider_definition.request_options || []
    override_options = provider_options[:request_options] || []

    Keyword.merge(definition_options, override_options)
  end

  defp legacy_api_key(:openai, app_config) do
    app_config[:api_key] || app_config[:openai_api_key]
  end

  defp legacy_api_key(_provider, _app_config), do: nil

  defp env_api_key(%{api_key_env: nil}), do: nil
  defp env_api_key(%{api_key_env: env_name}), do: System.get_env(env_name)

  defp merge_provider_overrides(base, overrides) do
    base
    |> normalize_provider_config()
    |> Map.merge(normalize_provider_config(overrides), fn _provider, current, override ->
      Keyword.merge(current, override)
    end)
  end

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

  defp parse_fallback_providers(nil), do: []
  defp parse_fallback_providers(""), do: []

  defp parse_fallback_providers(value) when is_binary(value) do
    value
    |> String.split(",", trim: true)
    |> Enum.map(&normalize_provider_id/1)
  end
end
