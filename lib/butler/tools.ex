defmodule Butler.Tools do
  @moduledoc """
  Tool normalization helpers for Butler.

  Host applications can provide tools as plain maps or modules that implement
  `Butler.Tool`.
  """

  @type tool :: %{
          required(:name) => String.t(),
          required(:description) => String.t(),
          optional(:scope) => atom() | nil,
          optional(:input_schema) => map() | nil,
          optional(:module) => module() | nil
        }

  def catalog(tools) when is_list(tools), do: Enum.map(tools, &normalize/1)
  def catalog(_tools), do: []

  def normalize(tool) when is_atom(tool) do
    if Butler.Tool in (tool.module_info(:attributes)[:behaviour] || []) do
      tool
      |> apply(:definition, [])
      |> normalize_definition()
      |> Map.put(:module, tool)
    else
      raise ArgumentError, "expected #{inspect(tool)} to implement Butler.Tool"
    end
  rescue
    UndefinedFunctionError ->
      raise ArgumentError, "expected #{inspect(tool)} to implement Butler.Tool"
  end

  def normalize(%{} = tool) do
    normalize_definition(tool)
  end

  def lookup(tools, name) do
    normalized_name = to_string(name)
    Enum.find(catalog(tools), &(&1.name == normalized_name))
  end

  @doc false
  # Looks a name up in a catalog that is already normalized. The name comes from a
  # model, so it is compared as is.
  def find(catalog, name), do: Enum.find(catalog, &(&1.name == name))

  @doc """
  Whether a tool only reads. A tool that does not say so is treated as a write.
  """
  def read?(%{scope: scope}), do: scope in [:read, "read"]

  @doc """
  The tool as provider tool APIs expect it: a name, a description and a JSON schema
  for an object. Adapters with native tool calling use this.
  """
  def function_spec(%{name: name, description: description, input_schema: schema}) do
    case schema do
      nil ->
        %{name: name, description: description, input_schema: %{type: "object", properties: %{}}}

      schema ->
        if to_string(schema["type"] || schema[:type]) == "object" do
          %{name: name, description: description, input_schema: schema}
        else
          # Not an object schema, so it can only be shown to the model as text.
          %{
            name: name,
            description: "#{description}\nArguments: #{Jason.encode!(schema)}",
            input_schema: %{type: "object"}
          }
        end
    end
  end

  defp normalize_definition(tool) do
    %{
      name: tool_name(tool),
      description: tool_description(tool),
      scope: tool_scope(tool),
      input_schema: Map.get(tool, :input_schema) || Map.get(tool, "input_schema"),
      module: Map.get(tool, :module) || Map.get(tool, "module")
    }
  end

  defp tool_name(tool) do
    tool
    |> fetch_required([:name, "name", :id, "id"])
    |> to_string()
  end

  defp tool_description(tool) do
    fetch_required(tool, [:description, "description"])
  end

  defp tool_scope(tool) do
    case Map.get(tool, :scope) || Map.get(tool, "scope") do
      nil -> nil
      scope when is_atom(scope) -> scope
      scope -> scope |> to_string() |> String.downcase()
    end
  end

  defp fetch_required(tool, keys) do
    Enum.find_value(keys, fn key -> Map.get(tool, key) end) ||
      raise ArgumentError, "missing required tool field from #{inspect(tool)}"
  end
end
