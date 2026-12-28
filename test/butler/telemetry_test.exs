defmodule Butler.TelemetryTest do
  use ExUnit.Case, async: true

  defmodule FakeProvider do
    @behaviour Butler.Providers.Provider

    @impl true
    def display_name, do: "Fake"

    @impl true
    def capabilities, do: %{tools: true, streaming: false, reasoning: false}

    @impl true
    def chat(_messages, %{provider: %{id: :broken}}), do: {:error, {:server_error, 500, "boom"}}

    def chat(messages, _context) do
      content =
        if Enum.any?(messages, &(&1.role == :tool)),
          do: %{assistant_message: "Done", tool_calls: []},
          else: %{
            assistant_message: "",
            tool_calls: [%{name: "lookup", arguments: %{q: "secret"}}]
          }

      {:ok, %{content: Jason.encode!(content), usage: %{input_tokens: 5, output_tokens: 1}}}
    end
  end

  @events [
    [:butler, :chat, :start],
    [:butler, :chat, :stop],
    [:butler, :model, :stop],
    [:butler, :tool, :stop],
    [:butler, :provider, :fallback]
  ]

  setup do
    ref = make_ref()
    :telemetry.attach_many(ref, @events, &__MODULE__.forward/4, self())
    on_exit(fn -> :telemetry.detach(ref) end)
  end

  # Handlers are global, so events from tests running at the same time are ignored.
  def forward(event, measurements, metadata, test) do
    if self() == test, do: send(test, {:event, event, measurements, metadata})
  end

  defp chat(opts) do
    fake = [adapter: FakeProvider, requires_api_key: false, requires_model: false]

    Butler.chat(
      [%{role: :user, content: "secret"}],
      Keyword.merge(
        [
          providers: [fake: fake, broken: fake],
          surface: :dashboard,
          tools: [%{name: "lookup", description: "Look up", scope: :read}],
          execute_tool: fn _name, _arguments, _context -> {:ok, "secret"} end
        ],
        opts
      )
    )
  end

  test "reports the chat, each model call and each tool" do
    assert {:ok, response} = chat(provider: :fake)
    assert response.usage["total_tokens"] == 12

    assert_received {:event, [:butler, :chat, :start], _measurements, start}
    assert %{stage: :chat, surface: :dashboard} = start

    assert_received {:event, [:butler, :model, :stop], %{duration: _duration}, model}
    assert %{provider: :fake, tool_calling: :text, status: :ok, usage: usage} = model
    assert usage["total_tokens"] == 6
    assert_received {:event, [:butler, :model, :stop], _measurements, _second_call}

    assert_received {:event, [:butler, :tool, :stop], %{duration: _duration}, tool}
    assert %{tool: "lookup", scope: :read, status: :ok} = tool

    assert_received {:event, [:butler, :chat, :stop], %{duration: _duration}, stop}
    assert %{status: :ok, provider: :fake, steps: 1, pending: 0} = stop
    assert stop.usage["total_tokens"] == 12

    refute inspect([start, model, tool, stop]) =~ "secret"
  end

  test "reports fallbacks and failures" do
    assert {:ok, %{provider: :fake}} = chat(provider: :broken, fallback_providers: [:fake])

    assert_received {:event, [:butler, :provider, :fallback], %{count: 1}, fallback}
    assert %{from: :broken, to: :fake, reason: "HTTP 500: boom"} = fallback

    assert {:error, _reason} = chat(provider: :broken, allow_internal_fallback: false)
    assert_received {:event, [:butler, :chat, :stop], _measurements, %{status: :ok}}

    assert_received {:event, [:butler, :chat, :stop], _measurements,
                     %{status: :error, error: "HTTP 500: boom"}}
  end

  test "keeps using the provider that worked" do
    assert {:ok, _response} = chat(provider: :broken, fallback_providers: [:fake])

    assert_received {:event, [:butler, :model, :stop], _measurements, %{provider: :broken}}
    refute_received {:event, [:butler, :model, :stop], _measurements, %{provider: :broken}}
  end
end
