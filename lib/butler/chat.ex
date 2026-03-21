defmodule Butler.Chat do
  @moduledoc """
  Provider-neutral chat entrypoint for Butler.

  `chat/2` accepts normalized conversation messages and host-supplied
  runtime options such as provider selection, tools, and instructions.
  """

  alias Butler.Config
  alias Butler.Providers
  alias Butler.Tools

  @default_instructions """
  You are Butler, a host-embedded assistant runtime.
  Stay within the host application's authorization boundaries.
  Do not claim that tools or write actions were executed unless the host confirms it.
  """

  def configured_provider(opts \\ []), do: Providers.current_provider(opts)

  def available_providers(opts \\ []), do: Providers.available_providers(opts)

  def chat(messages, opts \\ []) when is_list(messages) do
    tool_catalog = Tools.catalog(Keyword.get(opts, :tools, []))
    messages = normalize_messages(messages)
    base_context = base_context(tool_catalog, opts)
    provider_chain = provider_chain(opts)

    case attempt_provider_chain(messages, provider_chain, base_context, opts, []) do
      {:ok, response, resolution, warnings} ->
        {:ok, normalize_response(response, resolution, warnings)}

      {:error, reason, _warnings} ->
        {:error, reason}
    end
  end

  def format_error(:missing_api_key), do: "The selected provider is missing its API key."
  def format_error(:not_implemented), do: "The selected provider adapter is not implemented yet."
  def format_error(reason) when is_binary(reason), do: reason
  def format_error(reason), do: "Reason: #{inspect(reason)}."

  defp resolved_provider(opts) do
    case Keyword.fetch(opts, :provider) do
      {:ok, provider} -> Providers.resolve_provider(provider, opts)
      :error -> Providers.resolved_provider(opts)
    end
  end

  defp provider_chain(opts) do
    config = Config.from_opts(opts)
    primary = resolved_provider(opts)

    fallback_providers =
      config.fallback_providers
      |> List.wrap()
      |> Enum.map(&Providers.resolve_provider(&1, opts))

    [primary | fallback_providers]
    |> Enum.uniq_by(& &1.id)
  end

  defp base_context(tool_catalog, opts) do
    instructions =
      [
        Keyword.get(opts, :instructions, @default_instructions),
        render_tool_guide(tool_catalog)
      ]
      |> Enum.reject(&blank?/1)
      |> Enum.join("\n\n")

    (Keyword.get(opts, :context, %{}) || %{})
    |> Map.new()
    |> Map.merge(%{
      tools: tool_catalog,
      instructions: instructions,
      surface: Keyword.get(opts, :surface)
    })
  end

  defp attempt_provider_chain(messages, [resolution | rest], base_context, opts, warnings) do
    provider_settings =
      Providers.provider_settings(resolution.id, Keyword.put(opts, :provider, resolution.id))

    context =
      Map.merge(base_context, %{
        provider: resolution,
        provider_settings: provider_settings
      })

    case resolution.adapter.chat(messages, context) do
      {:ok, response} ->
        {:ok, response, resolution, Enum.reverse(warnings)}

      {:error, reason} ->
        next_warnings = maybe_add_warning(warnings, resolution, reason)

        case retryable_error?(reason) and rest != [] do
          true -> attempt_provider_chain(messages, rest, base_context, opts, next_warnings)
          false -> {:error, reason, Enum.reverse(next_warnings)}
        end
    end
  end

  defp attempt_provider_chain(_messages, [], _base_context, _opts, warnings) do
    {:error, :no_provider_available, Enum.reverse(warnings)}
  end

  defp maybe_add_warning(warnings, resolution, reason) do
    if retryable_error?(reason) do
      [
        "#{resolution.name} failed at runtime (#{format_error(reason)}). Trying the next provider."
        | warnings
      ]
    else
      warnings
    end
  end

  defp retryable_error?(:timeout), do: true
  defp retryable_error?(:econnrefused), do: true
  defp retryable_error?(:rate_limited), do: true
  defp retryable_error?(:server_error), do: true
  defp retryable_error?({:request_failed, _reason}), do: true
  defp retryable_error?({:timeout, _detail}), do: true
  defp retryable_error?({:rate_limited, _message}), do: true
  defp retryable_error?({:server_error, _status, _message}), do: true

  defp retryable_error?({:http_error, status, _message}) when status in [408, 409, 425, 429],
    do: true

  defp retryable_error?({:http_error, status, _message}) when status >= 500, do: true
  defp retryable_error?(_reason), do: false

  defp normalize_messages(messages) do
    Enum.map(messages, fn message ->
      %{
        role: normalize_role(message[:role] || message["role"]),
        content: message[:content] || message["content"] || ""
      }
    end)
  end

  defp normalize_role(role) when role in [:user, :assistant, :system, :tool], do: role
  defp normalize_role("user"), do: :user
  defp normalize_role("assistant"), do: :assistant
  defp normalize_role("system"), do: :system
  defp normalize_role("tool"), do: :tool

  defp normalize_role(role) when is_binary(role) do
    role
    |> String.downcase()
    |> normalize_role()
  end

  defp normalize_role(_role), do: :user

  defp normalize_response(response, resolution, warnings) do
    combined_warning =
      [resolution.warning | warnings]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" ")
      |> case do
        "" -> nil
        warning -> warning
      end

    %{
      content: response[:content] || response["content"] || "",
      provider: resolution.id,
      provider_name: resolution.name,
      model: resolution.model,
      suggested_tools: response[:suggested_tools] || response["suggested_tools"] || [],
      warning: combined_warning,
      usage: response[:usage] || response["usage"]
    }
  end

  defp render_tool_guide([]), do: nil

  defp render_tool_guide(tool_catalog) do
    lines =
      Enum.map(tool_catalog, fn tool ->
        base = "- #{tool.name} [scope=#{tool.scope || :unspecified}]: #{tool.description}"

        case tool[:input_schema] do
          nil -> base
          schema -> base <> "\n  input_schema: " <> Jason.encode!(schema)
        end
      end)

    """
    Available host tools:
    #{Enum.join(lines, "\n")}

    Use only these tool names when suggesting host actions. If a write-capable tool applies, prefer drafting the exact action the host should take.
    """
  end

  defp blank?(value), do: value in [nil, ""]
end
