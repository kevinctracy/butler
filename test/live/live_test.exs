defmodule Butler.LiveTest do
  @moduledoc """
  Runs Butler against real models. Excluded by default because it costs money.

      mix test --only live

  Reads ANTHROPIC_API_KEY, OPENAI_API_KEY and XAI_API_KEY, and skips a provider whose
  key is missing. Set OPENAI_MODEL or XAI_MODEL to choose a model. xAI needs one.
  """

  use ExUnit.Case, async: true

  @moduletag :live
  @moduletag timeout: 300_000

  @tools [
    %{
      name: "get_project",
      description: "Look up a project's name by its number.",
      scope: :read,
      input_schema: %{
        type: "object",
        properties: %{id: %{type: "integer", description: "The project number"}},
        required: ["id"]
      }
    },
    %{
      name: "archive_project",
      description: "Archive a project so that nobody can edit it.",
      scope: :write,
      input_schema: %{
        type: "object",
        properties: %{id: %{type: "integer", description: "The project number"}},
        required: ["id"]
      }
    }
  ]

  @providers [
    {:anthropic, "ANTHROPIC_API_KEY", "claude-sonnet-5-6"},
    {:openai, "OPENAI_API_KEY", System.get_env("OPENAI_MODEL", "gpt-5.4-mini")},
    {:xai, "XAI_API_KEY", System.get_env("XAI_MODEL")}
  ]

  for {provider, key, model} <- @providers, mode <- [:native, :text] do
    @tag skip: is_nil(System.get_env(key)) or is_nil(model)
    test "#{provider} (#{mode}): reads, recovers from an error, and proposes a write" do
      test = self()

      execute_tool = fn "get_project", %{"id" => id}, _context ->
        send(test, {:read, id})
        if id == 7, do: {:ok, %{name: "Apollo"}}, else: {:error, "Project #{id} does not exist."}
      end

      assert {:ok, response} =
               Butler.chat(
                 [
                   %{
                     role: :user,
                     content:
                       "Look up project 6. If it does not exist, look up project 7 instead. " <>
                         "Then archive the one you found, and tell me its name."
                   }
                 ],
                 provider: unquote(provider),
                 allow_internal_fallback: false,
                 provider_options: [
                   {unquote(provider),
                    [
                      api_key: System.fetch_env!(unquote(key)),
                      model: unquote(model),
                      tool_calling: unquote(mode)
                    ]}
                 ],
                 tools: @tools,
                 execute_tool: execute_tool,
                 hold_writes: true
               )

      assert_received {:read, 6}
      assert_received {:read, 7}
      assert [%{name: "archive_project", arguments: %{"id" => 7}}] = response.pending_tool_calls
      assert response.usage["total_tokens"] > 0
    end
  end
end
