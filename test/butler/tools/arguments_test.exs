defmodule Butler.Tools.ArgumentsTest do
  use ExUnit.Case, async: true

  alias Butler.Tools.Arguments

  @schema %{
    type: "object",
    properties: %{
      projectId: %{type: "integer"},
      status: %{type: "string", enum: ["open", "closed"]},
      notify: %{type: :boolean},
      budget: %{type: "number"},
      tags: %{type: "array", items: %{type: "string"}},
      owner: %{type: "object", properties: %{name: %{type: "string"}}, required: ["name"]},
      note: %{type: ["string", "null"]}
    },
    required: [:projectId]
  }

  test "accepts valid arguments unchanged" do
    arguments = %{
      "projectId" => 7,
      "status" => "open",
      "notify" => false,
      "budget" => 1.5,
      "tags" => ["a", "b"],
      "owner" => %{"name" => "Sam"},
      "note" => nil
    }

    assert Arguments.cast(arguments, @schema) == {:ok, arguments}
  end

  test "converts harmless type mismatches" do
    assert Arguments.cast(
             %{"projectId" => "7", "notify" => "true", "budget" => "12", "tags" => [1]},
             @schema
           ) ==
             {:ok, %{"projectId" => 7, "notify" => true, "budget" => 12, "tags" => ["1"]}}

    assert Arguments.cast(%{"projectId" => 7.0}, @schema) == {:ok, %{"projectId" => 7}}
  end

  test "matches differently spelled keys to the declared property" do
    for key <- ["project_id", "projectid", "Project ID"] do
      assert Arguments.cast(%{key => 7}, @schema) == {:ok, %{"projectId" => 7}}
    end

    assert Arguments.cast(%{"project_id" => 1, "projectId" => 2}, @schema) ==
             {:ok, %{"projectId" => 2}}
  end

  test "lists every problem in a form the model can act on" do
    assert {:error, message} =
             Arguments.cast(
               %{"status" => "paused", "tags" => ["a", %{}], "owner" => %{}, "notify" => "maybe"},
               @schema
             )

    assert message =~ "projectId is required"
    assert message =~ "status must be one of: open, closed"
    assert message =~ "tags[1] must be a string"
    assert message =~ "owner.name is required"
    assert message =~ "notify must be true or false"
  end

  test "rejects numbers that would lose information" do
    for value <- [7.5, "7.5", "seven", "", [7]] do
      assert {:error, "Invalid arguments: projectId must be an integer"} =
               Arguments.cast(%{"projectId" => value}, @schema)
    end
  end

  test "treats null as missing for a required property and as absent for an optional one" do
    assert {:error, "Invalid arguments: projectId is required"} =
             Arguments.cast(%{"projectId" => nil}, @schema)

    assert {:ok, %{"status" => nil}} =
             Arguments.cast(%{"projectId" => 1, "status" => nil}, @schema)
  end

  test "passes undeclared arguments and tools without an object schema through" do
    assert {:ok, %{"projectId" => 1, "extra" => [1]}} =
             Arguments.cast(%{"projectId" => 1, "extra" => [1]}, @schema)

    assert Arguments.cast(%{"a" => 1}, nil) == {:ok, %{"a" => 1}}
    assert Arguments.cast(%{"a" => 1}, %{type: "string"}) == {:ok, %{"a" => 1}}
  end
end
