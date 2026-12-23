defmodule Butler.ChatTest do
  use ExUnit.Case, async: true

  alias Butler.Chat

  defmodule CreateTournamentTool do
    @behaviour Butler.Tool

    @impl true
    def definition do
      %{
        name: :create_tournament,
        description: "Create a tournament for an organization the current user manages",
        scope: :write
      }
    end
  end

  defmodule ListOrganizationsTool do
    @behaviour Butler.Tool

    @impl true
    def definition do
      %{
        name: :list_organizations,
        description: "List the organizations the current user can manage",
        scope: :read
      }
    end
  end

  defmodule TimeoutProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Timeout Provider"

    @impl true
    def capabilities, do: %{tools: false, streaming: false, reasoning: true}

    @impl true
    def chat(_messages, _context), do: {:error, {:timeout, "request timed out"}}
  end

  defmodule BackupProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Backup Provider"

    @impl true
    def capabilities, do: %{tools: false, streaming: false, reasoning: true}

    @impl true
    def chat(_messages, _context) do
      {:ok, %{content: "Backup provider answered", suggested_tools: []}}
    end
  end

  defmodule EchoInstructionsProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Echo Instructions"

    @impl true
    def capabilities, do: %{tools: true, streaming: false, reasoning: true}

    @impl true
    def chat(_messages, context) do
      {:ok, %{content: context.instructions, suggested_tools: []}}
    end
  end

  defmodule FencedJsonProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Fenced JSON"

    @impl true
    def capabilities, do: %{tools: true, streaming: false, reasoning: true}

    @impl true
    def chat(messages, _context) do
      tool_messages = Enum.filter(messages, &(&1[:role] == :tool))

      response =
        case tool_messages do
          [] ->
            """
            I found the next action.

            ```json
            {
              "assistant_message": "Listing organizations first.",
              "tool_calls": [{"name": "list_organizations", "arguments": {}}],
              "done": false
            }
            ```
            """

          _tool_messages ->
            """
            ```json
            {
              "assistant_message": "Nightfall Esports, Riverton Athletics",
              "tool_calls": [],
              "done": true
            }
            ```
            """
        end

      {:ok, %{content: response}}
    end
  end

  defmodule CommentedJsonProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Commented JSON"

    @impl true
    def capabilities, do: %{tools: true, streaming: false, reasoning: true}

    @impl true
    def chat(messages, _context) do
      tool_messages = Enum.filter(messages, &(&1[:role] == :tool))

      response =
        case tool_messages do
          [] ->
            """
            Here is the JSON response:
            ```json
            {
              "assistant_message": "Listing organizations first.",
              "tool_calls": [
                {
                  "name": "list_organizations",
                  "arguments": {
                    "scope": "read" // valid scope
                  }
                }
              ],
              "done": false
            }
            ```
            """

          _tool_messages ->
            """
            ```json
            {
              "assistant_message": "Nightfall Esports, Riverton Athletics",
              "tool_calls": [],
              "done": true
            }
            ```
            """
        end

      {:ok, %{content: response}}
    end
  end

  defmodule VariantKeyJsonProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Variant Key JSON"

    @impl true
    def capabilities, do: %{tools: true, streaming: false, reasoning: true}

    @impl true
    def chat(messages, _context) do
      tool_messages = Enum.filter(messages, &(&1[:role] == :tool))

      response =
        case tool_messages do
          [] ->
            """
            {
              "assistant_message": "Listing organizations first.",
              "tool Calls": [
                {
                  "name": "list_organizations",
                  "arguments": {}
                }
              ],
              "done": false
            }
            """

          _tool_messages ->
            """
            {
              "assistant_message": "Nightfall Esports, Riverton Athletics",
              "tool_calls": [],
              "done": true
            }
            """
        end

      {:ok, %{content: response}}
    end
  end

  defmodule ExtractionProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Extraction Provider"

    @impl true
    def capabilities, do: %{tools: false, streaming: false, reasoning: true}

    @impl true
    def chat(_messages, _context) do
      {:ok,
       %{
         content: """
         ```json
         {
           "intent": "create_tournament_blueprint",
           "parameters": {
             "organization_name": "Nightfall Esports",
             "discipline_slug": "basketball",
             "format_type": "single_elimination",
             "entrant_count": 16,
             "auto_generate_mock_teams": true
           },
           "missing_parameters": [],
           "confidence": 0.94,
           "requires_confirmation": false,
           "clarification_question": null
         }
         ```
         """
       }}
    end
  end

  defmodule InvalidPlanProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Invalid Plan"

    @impl true
    def capabilities, do: %{tools: true, streaming: false, reasoning: true}

    @impl true
    def chat(messages, context), do: context[:test_fun].(messages, context)
  end

  defmodule MultiStepProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Multi Step"

    @impl true
    def capabilities, do: %{tools: true, streaming: false, reasoning: true}

    @impl true
    def chat(messages, _context) do
      tool_messages = Enum.filter(messages, &(&1[:role] == :tool))

      response =
        case tool_messages do
          [] ->
            %{
              "assistant_message" => "Checking which organizations are available first.",
              "tool_calls" => [%{"name" => "list_organizations", "arguments" => %{}}],
              "done" => false
            }

          [%{name: "list_organizations"}] ->
            %{
              "assistant_message" =>
                "Now creating the tournament under the resolved organization.",
              "tool_calls" => [
                %{
                  "name" => "create_tournament",
                  "arguments" => %{
                    "organization_id" => 42,
                    "name" => "World Cup Groups",
                    "format_type" => "pools_to_bracket"
                  }
                }
              ],
              "done" => false
            }

          _tool_messages ->
            %{
              "assistant_message" =>
                "Created the tournament and stopped after the required steps.",
              "tool_calls" => [],
              "done" => true
            }
        end

      {:ok, %{content: Jason.encode!(response)}}
    end
  end

  test "internal provider suggests relevant host tools for write requests" do
    tools = [
      CreateTournamentTool,
      %{
        name: :list_live_tournaments,
        description: "List tournaments that are currently in progress",
        scope: :read
      }
    ]

    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "Create a tournament for our robotics team"}],
               provider: :internal,
               tools: tools
             )

    assert response.provider == :internal
    assert response.content =~ "write-capable workflow"
    assert "create_tournament" in response.suggested_tools
  end

  test "internal provider can execute a matched tool and return the tool result summary" do
    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "Show tournaments needing setup"}],
               provider: :internal,
               tools: [
                 %{
                   name: :get_tournament_setup_blockers,
                   description: "Show tournaments that still need setup work",
                   scope: :read
                 }
               ],
               execute_tool: fn "get_tournament_setup_blockers",
                                %{"prompt" => _prompt},
                                _context ->
                 {:ok, %{content: "Spring Setup needs divisions.", tournament_ids: [7]}}
               end
             )

    assert response.content == "Spring Setup needs divisions."
    assert Enum.map(response.steps, & &1.tool) == ["get_tournament_setup_blockers"]
    assert response.tool_calls == []
  end

  test "internal provider reports when no matching tools are available" do
    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "List the events happening today"}],
               provider: :internal,
               tools: []
             )

    assert response.provider == :internal
    assert response.content =~ "No matching host tools were provided"
    assert response.suggested_tools == []
  end

  test "falls through retryable provider errors to the next configured provider" do
    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "Ping the assistant"}],
               provider: :private_llama,
               fallback_providers: [:backup_cloud],
               providers: [
                 private_llama: [
                   name: "Private Llama",
                   adapter: TimeoutProvider,
                   requires_api_key: false,
                   requires_model: false
                 ],
                 backup_cloud: [
                   name: "Backup Cloud",
                   adapter: BackupProvider,
                   requires_api_key: false,
                   requires_model: false
                 ]
               ]
             )

    assert response.provider == :backup_cloud
    assert response.provider_name == "Backup Cloud"
    assert response.content == "Backup provider answered"
    assert response.warning =~ "Private Llama failed at runtime"
    assert response.warning =~ "Trying the next provider"
  end

  test "returns an error instead of falling back to internal when internal fallback is disabled" do
    assert {:error, reason} =
             Chat.chat(
               [%{role: :user, content: "Ping the assistant"}],
               allow_internal_fallback: false
             )

    assert reason == "No AI provider is configured for Butler."
  end

  test "adds an MCP-style tool guide to provider instructions" do
    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "Create a tournament"}],
               provider: :echo_tools,
               tools: [CreateTournamentTool],
               providers: [
                 echo_tools: [
                   name: "Echo Tools",
                   adapter: EchoInstructionsProvider,
                   requires_api_key: false,
                   requires_model: false
                 ]
               ]
             )

    assert response.content =~ "Available host tools:"
    assert response.content =~ "create_tournament"
    assert response.content =~ "Create a tournament for an organization the current user manages"
    assert response.content =~ "Use concrete argument values only"
    assert response.content =~ "must exactly match one provided tool name"
    assert response.content =~ "Never abbreviate, alias, pluralize, camelCase"
    refute response.content =~ "\"input_schema\""
  end

  test "parses a fenced JSON tool envelope when the provider adds surrounding prose" do
    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "List my organizations"}],
               provider: :fenced_json,
               tools: [ListOrganizationsTool],
               execute_tool: fn "list_organizations", %{}, _context ->
                 {:ok, %{content: "Nightfall Esports, Riverton Athletics"}}
               end,
               providers: [
                 fenced_json: [
                   name: "Fenced JSON",
                   adapter: FencedJsonProvider,
                   requires_api_key: false,
                   requires_model: false
                 ]
               ]
             )

    assert response.content == "Nightfall Esports, Riverton Athletics"
    assert Enum.map(response.steps, & &1.tool) == ["list_organizations"]
  end

  test "parses commented fenced JSON from weaker local models" do
    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "List my organizations"}],
               provider: :commented_json,
               tools: [ListOrganizationsTool],
               execute_tool: fn "list_organizations", %{"scope" => "read"}, _context ->
                 {:ok, %{content: "Nightfall Esports, Riverton Athletics"}}
               end,
               providers: [
                 commented_json: [
                   name: "Commented JSON",
                   adapter: CommentedJsonProvider,
                   requires_api_key: false,
                   requires_model: false
                 ]
               ]
             )

    assert response.content == "Nightfall Esports, Riverton Athletics"
    assert Enum.map(response.steps, & &1.tool) == ["list_organizations"]
  end

  test "parses tool call envelopes with weak-model key spacing and casing variants" do
    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "List my organizations"}],
               provider: :variant_key_json,
               tools: [ListOrganizationsTool],
               execute_tool: fn "list_organizations", %{}, _context ->
                 {:ok, %{content: "Nightfall Esports, Riverton Athletics"}}
               end,
               providers: [
                 variant_key_json: [
                   name: "Variant Key JSON",
                   adapter: VariantKeyJsonProvider,
                   requires_api_key: false,
                   requires_model: false
                 ]
               ]
             )

    assert response.content == "Nightfall Esports, Riverton Athletics"
    assert Enum.map(response.steps, & &1.tool) == ["list_organizations"]
  end

  test "extracts a structured intent result for staged workflows" do
    intents = [
      %{
        name: "create_tournament_blueprint",
        description: "Create a tournament blueprint",
        parameters: %{
          organization_name: "Organization name",
          discipline_slug: "Discipline slug",
          format_type: "Bracket type"
        }
      },
      %{name: "unknown", description: "Fallback intent", parameters: %{}}
    ]

    assert {:ok, extraction} =
             Chat.extract_intent(
               [%{role: :user, content: "Build a 16 team basketball bracket in Nightfall"}],
               provider: :extraction_test,
               intents: intents,
               providers: [
                 extraction_test: [
                   name: "Extraction Test",
                   adapter: ExtractionProvider,
                   requires_api_key: false,
                   requires_model: false
                 ]
               ]
             )

    assert extraction.intent == "create_tournament_blueprint"
    assert extraction.parameters["organization_name"] == "Nightfall Esports"
    assert extraction.parameters["discipline_slug"] == "basketball"
    assert extraction.parameters["format_type"] == "single_elimination"
    assert extraction.parameters["entrant_count"] == 16
    assert extraction.parameters["auto_generate_mock_teams"] == true
    assert extraction.missing_parameters == []
    assert extraction.requires_confirmation == false
    assert extraction.clarification_question == nil
    assert extraction.confidence == 0.94
    assert extraction.provider == :extraction_test
    assert extraction.provider_name == "Extraction Test"
    assert extraction.raw_content =~ "\"intent\": \"create_tournament_blueprint\""
  end

  test "replaces malformed tool-plan prose with a friendly no-op message" do
    malformed_content = """
    I can help with that.

    ```json
    {
      "assistant_message": "Planning...",
      "tool_calls": [{"name": "create_tournament", "arguments": {"input_schema": {"type": "object"}}}]
    """

    provider = fn _messages, _context -> {:ok, %{content: malformed_content}} end

    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "Create a tournament"}],
               provider: :invalid_plan,
               tools: [CreateTournamentTool],
               providers: [
                 invalid_plan: [
                   name: "Invalid Plan",
                   adapter: InvalidPlanProvider,
                   requires_api_key: false,
                   requires_model: false
                 ]
               ],
               context: %{test_fun: provider}
             )

    assert response.content =~ "invalid tool plan"
    assert response.tool_calls == []
    assert response.steps == []
    assert response.raw_content =~ "\"tool_calls\""
  end

  test "ignores non-map tool call entries instead of crashing" do
    provider = fn _messages, _context ->
      {:ok,
       %{
         content:
           Jason.encode!(%{
             "assistant_message" => "Planning...",
             "tool_calls" => ["list_live_ops", "get_tournament_setup_blockers"],
             "done" => false
           })
       }}
    end

    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "Show live ops"}],
               provider: :invalid_tool_shape,
               providers: [
                 invalid_tool_shape: [
                   name: "Invalid Tool Shape",
                   adapter: InvalidPlanProvider,
                   requires_api_key: false,
                   requires_model: false
                 ]
               ],
               context: %{test_fun: provider}
             )

    assert response.tool_calls == []
    assert response.content == "Planning..."
  end

  test "ignores fenced JSON objects that are not valid agent envelopes" do
    provider = fn _messages, _context ->
      {:ok,
       %{
         content: """
         Here is some analysis:

         ```json
         {"id": 3, "name": "Nightfall Esports"}
         ```
         """
       }}
    end

    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "Create a tournament in Nightfall"}],
               provider: :non_envelope_json,
               providers: [
                 non_envelope_json: [
                   name: "Non Envelope JSON",
                   adapter: InvalidPlanProvider,
                   requires_api_key: false,
                   requires_model: false
                 ]
               ],
               context: %{test_fun: provider}
             )

    assert response.content =~ "invalid tool plan"
    assert response.tool_calls == []
    assert response.raw_content =~ "\"id\": 3"
  end

  test "runs a multi-step tool loop through the host executor" do
    tools = [ListOrganizationsTool, CreateTournamentTool]

    execute_tool = fn
      "list_organizations", %{}, _context ->
        {:ok,
         %{
           organizations: [%{id: 42, name: "Nightfall Esports"}],
           content: "Found Nightfall Esports"
         }}

      "create_tournament", %{"organization_id" => 42, "name" => "World Cup Groups"}, _context ->
        {:ok, %{tournament_id: 99, content: "Tournament created"}}
    end

    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "Create the world cup groups under Nightfall"}],
               provider: :multi_step,
               tools: tools,
               execute_tool: execute_tool,
               providers: [
                 multi_step: [
                   name: "Multi Step",
                   adapter: MultiStepProvider,
                   requires_api_key: false,
                   requires_model: false
                 ]
               ]
             )

    assert response.content =~ "Created the tournament"
    assert length(response.steps) == 2
    assert Enum.map(response.steps, & &1.tool) == ["list_organizations", "create_tournament"]
    assert Enum.at(response.steps, 1).result["tournament_id"] == 99
  end

  test "keeps nil, booleans and structs intact in tool step results" do
    execute_tool = fn
      "list_organizations", _arguments, _context ->
        {:ok, %{organizations: [], archived_at: nil, active: true, starts_on: ~D[2026-12-22]}}

      "create_tournament", _arguments, _context ->
        {:ok, %{tournament_id: 99}}
    end

    assert {:ok, response} =
             Chat.chat(
               [%{role: :user, content: "Create the world cup groups under Nightfall"}],
               provider: :multi_step,
               tools: [ListOrganizationsTool, CreateTournamentTool],
               execute_tool: execute_tool,
               providers: [
                 multi_step: [
                   name: "Multi Step",
                   adapter: MultiStepProvider,
                   requires_api_key: false,
                   requires_model: false
                 ]
               ]
             )

    assert %{result: result} = Enum.find(response.steps, &(&1.tool == "list_organizations"))
    assert result["archived_at"] == nil
    assert result["active"] == true
    assert %{"year" => 2026, "month" => 12, "day" => 22} = result["starts_on"]
  end
end
