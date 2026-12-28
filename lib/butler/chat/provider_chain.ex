defmodule Butler.Chat.ProviderChain do
  @moduledoc false
  # The providers to try for a conversation, in order, and the settings each one is
  # allowed to see.

  alias Butler.Chat.Errors
  alias Butler.Config
  alias Butler.Providers
  alias Butler.Telemetry

  # Each entry carries the options to call that provider with. Top-level settings
  # describe the primary provider, so a fallback gets only what is configured
  # under its own id.
  def build(opts) do
    config = Config.from_opts(opts)
    fallback_opts = opts |> Keyword.drop([:model, :api_base]) |> drop_shared_provider_options()

    fallbacks =
      config.fallback_providers
      |> List.wrap()
      |> Enum.map(&{Providers.resolve_provider(&1, fallback_opts), fallback_opts})

    Enum.uniq_by([{primary(opts), opts} | fallbacks], fn {resolution, _opts} -> resolution.id end)
  end

  @doc "The options for a stage that can have its own provider and model."
  def stage_opts(opts, stage) do
    opts = switch_provider(opts, stage_setting(opts, :stage_providers, stage, "provider"))
    Keyword.put(opts, :model, stage_setting(opts, :stage_models, stage, "model") || opts[:model])
  end

  @doc """
  Sends one request to the first provider that can answer it.

  `prepare` builds the messages and context for a provider, because they depend on
  how that provider calls tools.

  The returned chain starts at the provider that answered. Using it for the next turn
  keeps a conversation with one model instead of trying a failed provider every time.
  """
  def request(chain, stage, prepare), do: request(chain, stage, prepare, [], nil)

  defp request([{%{ready?: false} = resolution, _opts} | rest], stage, prepare, warnings, failure) do
    message = resolution.status.message

    case rest do
      [] ->
        # A provider that was tried and failed says more than one that is not set up.
        {:error, failure || message}

      [{next, _next_opts} | _more] ->
        fallback(stage, resolution, next, message)
        warning = "#{resolution.name} is not ready (#{message}). Trying the next provider."
        request(rest, stage, prepare, warnings ++ [warning], failure)
    end
  end

  defp request([{resolution, opts} | rest] = chain, stage, prepare, warnings, _failure) do
    case call(resolution, opts, stage, prepare) do
      {:ok, response} ->
        {:ok, %{response: response, resolution: resolution, warnings: warnings}, chain}

      {:error, reason} ->
        if rest != [] and Errors.retryable?(reason) do
          [{next, _next_opts} | _more] = rest
          fallback(stage, resolution, next, Errors.format(reason))

          warning =
            "#{resolution.name} failed at runtime (#{Errors.format(reason)}). Trying the next provider."

          request(rest, stage, prepare, warnings ++ [warning], reason)
        else
          {:error, reason}
        end
    end
  end

  defp request([], _stage, _prepare, _warnings, _failure), do: {:error, :no_provider_available}

  defp call(resolution, opts, stage, prepare) do
    settings =
      Providers.provider_settings(resolution.id, Keyword.put(opts, :provider, resolution.id))

    {messages, context} = prepare.(resolution)
    context = Map.merge(context, %{provider: resolution, provider_settings: settings})

    metadata = %{
      stage: stage,
      provider: resolution.id,
      model: resolution.model,
      tool_calling: context.tool_calling
    }

    Telemetry.span(:model, metadata, fn ->
      case resolution.adapter.chat(messages, context) do
        {:ok, response} ->
          response = normalize_response(response)
          {{:ok, response}, %{status: :ok, usage: response.usage}}

        {:error, reason} ->
          {{:error, reason}, %{status: :error, error: Errors.format(reason)}}
      end
    end)
  end

  defp normalize_response(response) do
    %{
      content: response[:content] || response["content"] || "",
      tool_calls: response[:tool_calls] || response["tool_calls"] || [],
      suggested_tools: response[:suggested_tools] || response["suggested_tools"] || [],
      usage: Butler.Usage.normalize(response[:usage] || response["usage"]),
      replay: response[:replay]
    }
  end

  defp fallback(stage, from, to, reason) do
    Telemetry.fallback(%{stage: stage, from: from.id, to: to.id, reason: reason})
  end

  defp primary(opts) do
    case Keyword.fetch(opts, :provider) do
      {:ok, provider} -> Providers.resolve_provider(provider, opts)
      :error -> Providers.resolved_provider(opts)
    end
  end

  defp stage_setting(opts, group, stage, name) do
    Map.get(Keyword.get(opts, group) || %{}, stage) || Keyword.get(opts, :"#{stage}_#{name}")
  end

  # A stage that uses a different provider must not inherit the main provider's
  # model or credentials. `:api_base` is kept because it is the only way to set the
  # URL for a stage.
  defp switch_provider(opts, nil), do: opts

  defp switch_provider(opts, provider) do
    if same_provider?(provider, opts[:provider]) do
      opts
    else
      opts
      |> Keyword.delete(:model)
      |> drop_shared_provider_options()
      |> Keyword.put(:provider, provider)
    end
  end

  defp same_provider?(left, right), do: provider_key(left) == provider_key(right)

  defp provider_key(provider), do: provider |> to_string() |> String.trim() |> String.downcase()

  defp drop_shared_provider_options(opts) do
    case Keyword.fetch(opts, :provider_options) do
      {:ok, options} ->
        Keyword.put(opts, :provider_options, Config.drop_shared_provider_options(options))

      :error ->
        opts
    end
  end
end
