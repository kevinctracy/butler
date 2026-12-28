defmodule Butler.Tools.Arguments do
  @moduledoc """
  Checks a model's tool arguments against the tool's `input_schema`.

  Covers the parts of JSON Schema that tools use to describe their input: `type`,
  `properties`, `required`, `items` and `enum`. Other keywords are ignored.

  Harmless mismatches are converted instead of rejected: `"7"` for an integer, `7`
  for a string, and a key spelled differently from the declared property, such as
  `project_id` for `projectId`.
  """

  @doc """
  Returns the converted arguments, or a message that tells the model what to fix.
  """
  @spec cast(map(), map() | nil) :: {:ok, map()} | {:error, String.t()}
  def cast(arguments, schema) when is_map(schema) do
    case stringify(schema) do
      %{"type" => "object"} = schema ->
        case cast_object(arguments, schema, "") do
          {:ok, arguments} -> {:ok, arguments}
          {:error, errors} -> {:error, "Invalid arguments: " <> Enum.join(errors, "; ")}
        end

      _other ->
        {:ok, arguments}
    end
  end

  def cast(arguments, _schema), do: {:ok, arguments}

  defp cast_object(object, schema, path) when is_map(object) do
    properties = schema["properties"] || %{}
    object = rename_keys(object, properties)

    missing =
      for name <- schema["required"] || [], is_nil(object[name]) do
        "#{path}#{name} is required"
      end

    {object, invalid} =
      Enum.reduce(object, {object, []}, fn {name, value}, {object, errors} ->
        with %{} = property <- properties[name],
             false <- is_nil(value),
             {:error, new_errors} <- cast_value(value, property, "#{path}#{name}") do
          {object, errors ++ new_errors}
        else
          {:ok, cast} -> {Map.put(object, name, cast), errors}
          _undeclared_or_null -> {object, errors}
        end
      end)

    case missing ++ invalid do
      [] -> {:ok, object}
      errors -> {:error, errors}
    end
  end

  defp cast_object(_value, _schema, path) do
    {:error, ["#{String.trim_trailing(path, ".")} must be an object"]}
  end

  defp cast_value(value, schema, path) do
    with {:ok, value} <- cast_type(value, List.wrap(schema["type"]), schema, path) do
      check_enum(value, schema["enum"], path)
    end
  end

  defp cast_type(value, [], _schema, _path), do: {:ok, value}
  defp cast_type(value, [type], schema, path), do: cast_one(type, value, schema, path)

  defp cast_type(value, types, schema, path) do
    Enum.find_value(
      types,
      {:error, ["#{path} must be one of: #{Enum.join(types, ", ")}"]},
      fn type ->
        case cast_one(type, value, schema, path) do
          {:ok, value} -> {:ok, value}
          {:error, _errors} -> nil
        end
      end
    )
  end

  defp cast_one("integer", value, _schema, _path) when is_integer(value), do: {:ok, value}

  defp cast_one("integer", value, _schema, path) when is_float(value) do
    if trunc(value) == value,
      do: {:ok, trunc(value)},
      else: {:error, ["#{path} must be an integer"]}
  end

  defp cast_one("integer", value, _schema, path) do
    with true <- is_binary(value), {integer, ""} <- Integer.parse(String.trim(value)) do
      {:ok, integer}
    else
      _other -> {:error, ["#{path} must be an integer"]}
    end
  end

  defp cast_one("number", value, _schema, _path) when is_number(value), do: {:ok, value}

  defp cast_one("number", value, _schema, path) do
    with true <- is_binary(value), {number, ""} <- parse_number(String.trim(value)) do
      {:ok, number}
    else
      _other -> {:error, ["#{path} must be a number"]}
    end
  end

  defp cast_one("boolean", value, _schema, _path) when is_boolean(value), do: {:ok, value}
  defp cast_one("boolean", "true", _schema, _path), do: {:ok, true}
  defp cast_one("boolean", "false", _schema, _path), do: {:ok, false}
  defp cast_one("boolean", _value, _schema, path), do: {:error, ["#{path} must be true or false"]}

  defp cast_one("string", value, _schema, _path) when is_binary(value), do: {:ok, value}

  defp cast_one("string", value, _schema, _path) when is_number(value),
    do: {:ok, to_string(value)}

  defp cast_one("string", _value, _schema, path), do: {:error, ["#{path} must be a string"]}

  defp cast_one("array", value, schema, path) when is_list(value) do
    items = schema["items"] || %{}

    {values, errors} =
      value
      |> Enum.with_index()
      |> Enum.reduce({[], []}, fn {item, index}, {values, errors} ->
        case cast_value(item, items, "#{path}[#{index}]") do
          {:ok, item} -> {[item | values], errors}
          {:error, new_errors} -> {values, errors ++ new_errors}
        end
      end)

    if errors == [], do: {:ok, Enum.reverse(values)}, else: {:error, errors}
  end

  defp cast_one("array", _value, _schema, path), do: {:error, ["#{path} must be a list"]}
  defp cast_one("object", value, schema, path), do: cast_object(value, schema, path <> ".")
  defp cast_one("null", nil, _schema, _path), do: {:ok, nil}
  defp cast_one("null", _value, _schema, path), do: {:error, ["#{path} must be null"]}
  defp cast_one(_unknown_type, value, _schema, _path), do: {:ok, value}

  defp check_enum(value, enum, path) when is_list(enum) do
    if Enum.any?(enum, &(&1 == value)) do
      {:ok, value}
    else
      {:error, ["#{path} must be one of: #{Enum.map_join(enum, ", ", &to_string/1)}"]}
    end
  end

  defp check_enum(value, _enum, _path), do: {:ok, value}

  defp parse_number(value) do
    case Integer.parse(value) do
      {integer, ""} -> {integer, ""}
      _other -> Float.parse(value)
    end
  end

  # Gives each argument the declared property's spelling. An exact match wins over
  # a loose one.
  defp rename_keys(object, properties) do
    by_loose_name = Map.new(properties, fn {name, _property} -> {loose(name), name} end)

    {exact, other} = Enum.split_with(object, fn {key, _value} -> is_map_key(properties, key) end)

    Enum.reduce(other, Map.new(exact), fn {key, value}, renamed ->
      key = to_string(key)
      Map.put_new(renamed, Map.get(by_loose_name, loose(key), key), value)
    end)
  end

  defp loose(name), do: name |> String.downcase() |> String.replace(~r/[^a-z0-9]+/, "")

  # Schemas are written with atom or string keys, and sometimes atom values.
  defp stringify(%{} = map),
    do: Map.new(map, fn {key, value} -> {to_string(key), stringify(value)} end)

  defp stringify(list) when is_list(list), do: Enum.map(list, &stringify/1)
  defp stringify(value) when is_boolean(value) or is_nil(value), do: value
  defp stringify(value) when is_atom(value), do: Atom.to_string(value)
  defp stringify(value), do: value
end
