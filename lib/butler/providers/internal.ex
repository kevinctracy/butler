defmodule Butler.Providers.Internal do
  @moduledoc """
  Local planning adapter used when Butler is running without a live model provider.

  This adapter ranks the supplied host tools against the latest user message and
  returns a simulated next-step suggestion. It is useful for local development and
  as a safe fallback when a configured provider is unavailable.
  """

  @behaviour Butler.Providers.Provider

  alias Butler.Tools

  @impl true
  def display_name, do: "Internal"

  @impl true
  def capabilities do
    %{tools: true, streaming: true, reasoning: true}
  end

  @impl true
  def chat(messages, context) do
    case latest_tool_message(messages) do
      nil ->
        latest_user_message = latest_user_message(messages)
        tools = Tools.catalog(context[:tools] || [])
        matching_tools = rank_tools(latest_user_message, tools)
        write_intent? = write_intent?(latest_user_message)

        {:ok,
         %{
           content: build_response(matching_tools, write_intent?),
           suggested_tools: Enum.map(matching_tools, & &1.name),
           tool_calls: build_tool_calls(matching_tools, latest_user_message),
           mode: :simulated
         }}

      tool_message ->
        {:ok,
         %{
           content: summarize_tool_message(tool_message),
           suggested_tools: [],
           tool_calls: [],
           mode: :simulated
         }}
    end
  end

  defp latest_user_message(messages) do
    messages
    |> Enum.reverse()
    |> Enum.find_value(fn
      %{role: role, content: content} when role in [:user, "user"] -> content
      _message -> nil
    end)
    |> to_string()
  end

  defp latest_tool_message(messages) do
    messages
    |> Enum.reverse()
    |> Enum.find(fn
      %{role: role} when role in [:tool, "tool"] -> true
      _message -> false
    end)
  end

  defp build_response([], true) do
    """
    I am using Butler's internal planning provider, so this is a local orchestration draft rather than a live model response.

    This looks like a write-capable workflow, but no matching host tools were provided for it yet. Add tool definitions for the actions you want Butler to plan, and keep execution and authorization in the host application.
    """
  end

  defp build_response([], false) do
    """
    I am using Butler's internal planning provider, so this is a local orchestration draft rather than a live model response.

    No matching host tools were provided for this request. Pass a tool catalog from the host app if you want Butler to suggest which operations it should use.
    """
  end

  defp build_response(matching_tools, true) do
    tool_list = Enum.map_join(matching_tools, ", ", &"`#{&1.name}`")

    """
    I am using Butler's internal planning provider, so this is a local orchestration draft rather than a live model response.

    The most relevant host tools for this request look like #{tool_list}. This appears to be a write-capable workflow, so the host application should confirm scope and permissions before executing anything.
    """
  end

  defp build_response(matching_tools, false) do
    tool_list = Enum.map_join(matching_tools, ", ", &"`#{&1.name}`")

    """
    I am using Butler's internal planning provider, so this is a local orchestration draft rather than a live model response.

    The most relevant host tools for this request look like #{tool_list}. This appears to be a read-oriented or advisory workflow, so Butler can use those tool definitions to plan the next step once the host app wires execution.
    """
  end

  defp rank_tools(message, tools) do
    tokens = message_tokens(message)

    tools
    |> Enum.map(fn tool -> {tool, tool_score(tool, tokens, message)} end)
    |> Enum.filter(fn {_tool, score} -> score > 0 end)
    |> Enum.sort_by(fn {_tool, score} -> -score end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.take(3)
  end

  defp message_tokens(message) do
    message
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9_]+/u, " ")
    |> String.split()
    |> Enum.filter(&(String.length(&1) > 2))
    |> MapSet.new()
  end

  defp tool_score(tool, tokens, message) do
    haystack =
      [tool.name, tool.description, tool.scope && Atom.to_string(tool.scope)]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" ")
      |> String.downcase()

    token_hits = Enum.count(tokens, &String.contains?(haystack, &1))

    exact_name_hit =
      if String.contains?(String.downcase(message), humanize_name(tool.name)), do: 2, else: 0

    token_hits + exact_name_hit
  end

  defp humanize_name(name) do
    name
    |> to_string()
    |> String.replace("_", " ")
  end

  defp write_intent?(message) do
    lowered = String.downcase(message)

    Enum.any?(
      ["create", "update", "delete", "remove", "assign", "publish", "start", "generate"],
      &String.contains?(lowered, &1)
    )
  end

  defp build_tool_calls([], _message), do: []

  defp build_tool_calls([tool | _rest], message) do
    [
      %{
        name: tool.name,
        arguments: %{"prompt" => message}
      }
    ]
  end

  defp summarize_tool_message(%{content: content, name: tool_name}) do
    case Jason.decode(content) do
      {:ok, %{"status" => "ok", "payload" => payload}} ->
        payload_content(payload, tool_name)

      {:ok, %{"status" => "error", "payload" => payload}} ->
        "The host tool `#{tool_name}` failed: #{payload_content(payload, tool_name)}"

      _error ->
        content
    end
  end

  defp payload_content(%{"content" => content}, _tool_name) when is_binary(content), do: content

  defp payload_content(%{} = payload, tool_name),
    do: "Completed `#{tool_name}` with #{Jason.encode!(payload)}"

  defp payload_content(payload, tool_name),
    do: "Completed `#{tool_name}` with #{inspect(payload)}"
end
