defmodule Butler.Chat.Intents do
  @moduledoc false
  # The prompt for `Butler.extract_intent/2` and the parsing of its answer.

  alias Butler.Chat.LooseJSON

  def normalize(intents) when is_list(intents) do
    Enum.map(intents, fn intent ->
      %{
        name: to_string(intent[:name] || intent["name"] || "unknown"),
        description: intent[:description] || intent["description"] || "",
        parameters: Map.new(intent[:parameters] || intent["parameters"] || %{})
      }
    end)
  end

  def normalize(_intents), do: []

  def instructions(host_instructions, intents) do
    [host_instructions, guide(intents), contract()]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
  end

  def parse(content) do
    with {:ok, extraction} <- LooseJSON.decode_object(content) do
      extraction = LooseJSON.normalize_keys_deep(extraction)

      {:ok,
       %{
         intent: extraction["intent"] || "unknown",
         parameters: LooseJSON.to_object(extraction["parameters"]),
         missing_parameters:
           extraction["missing_parameters"] |> List.wrap() |> Enum.map(&to_string/1),
         confidence: confidence(extraction["confidence"]),
         requires_confirmation: extraction["requires_confirmation"] == true,
         clarification_question: blank_to_nil(extraction["clarification_question"]),
         content: content
       }}
    end
  end

  defp confidence(value) when is_number(value), do: value / 1

  defp confidence(value) when is_binary(value) do
    case Float.parse(String.trim(value)) do
      {confidence, _rest} -> confidence
      :error -> 0.0
    end
  end

  defp confidence(_value), do: 0.0

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp guide([]), do: nil

  defp guide(intents) do
    lines =
      Enum.map(intents, fn intent ->
        parameters =
          Enum.map_join(intent.parameters, ", ", fn {name, description} ->
            "#{name}: #{description}"
          end)

        base = "- #{intent.name}: #{intent.description}"
        if parameters == "", do: base, else: base <> "\n  parameters: " <> parameters
      end)

    """
    Available host intents:
    #{Enum.join(lines, "\n")}

    Choose exactly one intent from this list when the request matches one.
    Return only concrete parameter values. Do not echo the schema.
    """
  end

  defp contract do
    """
    Respond with JSON only using exactly this shape:
    {
      "intent": "intent_name_or_unknown",
      "parameters": {"key": "value"},
      "missing_parameters": ["field_name"],
      "confidence": 0.0,
      "requires_confirmation": false,
      "clarification_question": null
    }

    Rules:
    - The `intent` must exactly match one provided host intent name, or `unknown`.
    - Return only one JSON object with no markdown, code fences, or prose.
    - `parameters` must include only concrete values inferred from the user's request.
    - If required information is missing, list it in `missing_parameters`.
    - Ask at most one short clarification question in `clarification_question`.
    - Use a confidence value between 0.0 and 1.0.
    """
  end
end
