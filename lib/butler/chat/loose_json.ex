defmodule Butler.Chat.LooseJSON do
  @moduledoc false
  # Reads JSON objects out of model text: fenced blocks, surrounding prose,
  # comments and trailing commas. Small models produce all of these.

  @doc """
  Returns the first JSON object in `content` that `accept?` allows, or `:error`.
  """
  def decode_object(content, accept? \\ fn _object -> true end)

  def decode_object(content, accept?) when is_binary(content) do
    content
    |> candidates()
    |> Enum.find_value(:error, fn candidate ->
      with {:ok, %{} = object} <- Jason.decode(candidate), true <- accept?.(object) do
        {:ok, object}
      else
        _other -> nil
      end
    end)
  end

  def decode_object(_content, _accept?), do: :error

  @doc "Reads a value that should be an object but may have arrived as a JSON string."
  def to_object(value) when value in [nil, ""], do: %{}
  def to_object(%{} = value), do: value

  def to_object(value) when is_binary(value) do
    case Jason.decode(value) do
      {:ok, %{} = decoded} -> decoded
      _error -> %{"value" => value}
    end
  end

  def to_object(value), do: %{"value" => value}

  @doc "Turns keys such as `\"tool Calls\"` into `\"tool_calls\"`, one level deep."
  def normalize_keys(object) when is_map(object) do
    Map.new(object, fn {key, value} -> {normalize_key(key), value} end)
  end

  @doc "Like `normalize_keys/1`, at every level."
  def normalize_keys_deep(value) when is_map(value) do
    Map.new(value, fn {key, nested} -> {normalize_key(key), normalize_keys_deep(nested)} end)
  end

  def normalize_keys_deep(value) when is_list(value), do: Enum.map(value, &normalize_keys_deep/1)
  def normalize_keys_deep(value), do: value

  defp normalize_key(key) do
    key
    |> to_string()
    |> String.trim()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/u, "_")
  end

  defp candidates(content) do
    [content | fenced_blocks(content)]
    |> Enum.reject(&(&1 == ""))
    |> Enum.flat_map(fn candidate ->
      if probably_json?(candidate), do: [candidate, repair(candidate)], else: [candidate]
    end)
    |> Enum.uniq()
  end

  defp fenced_blocks(content) do
    Regex.scan(~r/```(?:json)?\s*(\{.*?\})\s*```/s, content, capture: :all_but_first)
    |> Enum.map(fn [json] -> json end)
  end

  defp probably_json?(content) do
    String.starts_with?(String.trim_leading(content), "{") or
      String.contains?(content, "```") or
      String.contains?(String.downcase(content), "json response")
  end

  defp repair(content) do
    content
    |> strip_code_fences()
    |> outer_object()
    |> strip_comments()
    |> strip_trailing_commas()
    |> String.trim()
  end

  defp strip_code_fences(content) do
    content
    |> String.replace(~r/```(?:json)?/u, "")
    |> String.replace("```", "")
  end

  defp outer_object(content) do
    case :binary.match(content, "{") do
      :nomatch ->
        content

      {start, _length} ->
        prefix = binary_part(content, 0, start)
        suffix = binary_part(content, start, byte_size(content) - start)
        balanced_braces(suffix, prefix)
    end
  end

  defp balanced_braces(string, prefix) do
    {result, _depth} =
      string
      |> String.graphemes()
      |> Enum.reduce_while({"", 0}, fn char, {acc, depth} ->
        case char do
          "{" -> {:cont, {acc <> char, depth + 1}}
          "}" when depth == 1 -> {:halt, {acc <> char, 0}}
          "}" -> {:cont, {acc <> char, depth - 1}}
          _char when depth > 0 -> {:cont, {acc <> char, depth}}
          _char -> {:cont, {acc, depth}}
        end
      end)

    if result == "", do: prefix <> string, else: result
  end

  defp strip_comments(content), do: Regex.replace(~r/\s+\/\/[^\n\r]*/u, content, "")
  defp strip_trailing_commas(content), do: Regex.replace(~r/,\s*([}\]])/u, content, "\\1")
end
