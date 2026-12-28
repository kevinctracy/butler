defmodule Butler.Usage do
  @moduledoc false

  # Providers disagree on names. Butler reports the Chat Completions ones.
  @aliases %{
    "input_tokens" => "prompt_tokens",
    "output_tokens" => "completion_tokens",
    "input_tokens_details" => "prompt_tokens_details",
    "output_tokens_details" => "completion_tokens_details"
  }

  def normalize(usage) when is_map(usage) do
    usage
    |> Map.new(fn {key, value} ->
      key = to_string(key)
      {Map.get(@aliases, key, key), value}
    end)
    |> put_total()
  end

  def normalize(_usage), do: nil

  @doc "Adds the usage of one model call to a running total."
  def add(nil, usage), do: usage
  def add(total, nil), do: total
  def add(total, usage), do: Map.merge(total, usage, fn _key, left, right -> sum(left, right) end)

  defp sum(left, right) when is_number(left) and is_number(right), do: left + right
  defp sum(left, right) when is_map(left) and is_map(right), do: add(left, right)
  defp sum(left, nil), do: left
  defp sum(_left, right), do: right

  defp put_total(%{"total_tokens" => total} = usage) when is_number(total), do: usage

  defp put_total(%{"prompt_tokens" => prompt, "completion_tokens" => completion} = usage)
       when is_number(prompt) and is_number(completion) do
    Map.put(usage, "total_tokens", prompt + completion)
  end

  defp put_total(usage), do: usage
end
