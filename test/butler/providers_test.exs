defmodule Butler.ProvidersTest do
  use ExUnit.Case, async: true

  alias Butler.Providers
  alias Butler.Providers.Anthropic
  alias Butler.Providers.Internal
  alias Butler.Providers.OpenAI
  alias Butler.Providers.OpenAICompatible

  defmodule TestHTTPServer do
    use GenServer

    def start_link(opts) do
      GenServer.start_link(__MODULE__, opts)
    end

    @impl true
    def init(opts) do
      {:ok, listen_socket} =
        :gen_tcp.listen(0, [
          :binary,
          packet: :raw,
          active: false,
          reuseaddr: true,
          ip: {127, 0, 0, 1}
        ])

      {:ok, port} = :inet.port(listen_socket)

      state = %{
        listen_socket: listen_socket,
        port: port,
        parent: Keyword.fetch!(opts, :parent),
        status: Keyword.get(opts, :status, 200),
        body: Keyword.fetch!(opts, :body)
      }

      send(state.parent, {:http_server_started, self(), port})

      {:ok, state, {:continue, :accept}}
    end

    @impl true
    def handle_continue(:accept, state) do
      {:ok, socket} = :gen_tcp.accept(state.listen_socket)
      request = read_request(socket)
      send(state.parent, {:http_request, request})
      response_body = Jason.encode!(state.body)

      :ok =
        :gen_tcp.send(socket, [
          "HTTP/1.1 #{state.status} OK\r\n",
          "content-type: application/json\r\n",
          "content-length: #{byte_size(response_body)}\r\n",
          "connection: close\r\n",
          "\r\n",
          response_body
        ])

      :gen_tcp.close(socket)
      {:noreply, state}
    end

    defp read_request(socket) do
      data = recv_until_headers(socket, "")
      [head, body] = String.split(data, "\r\n\r\n", parts: 2)
      [request_line | header_lines] = String.split(head, "\r\n")
      [method, path, _version] = String.split(request_line, " ", parts: 3)

      headers =
        Map.new(header_lines, fn line ->
          [key, value] = String.split(line, ":", parts: 2)
          {String.downcase(key), String.trim(value)}
        end)

      content_length =
        headers
        |> Map.get("content-length", "0")
        |> String.to_integer()

      body = recv_body(socket, body, content_length)

      %{method: method, path: path, headers: headers, body: Jason.decode!(body)}
    end

    defp recv_until_headers(socket, acc) do
      if String.contains?(acc, "\r\n\r\n") do
        acc
      else
        {:ok, chunk} = :gen_tcp.recv(socket, 0, 5_000)
        recv_until_headers(socket, acc <> chunk)
      end
    end

    defp recv_body(_socket, body, content_length) when byte_size(body) >= content_length do
      binary_part(body, 0, content_length)
    end

    defp recv_body(socket, body, content_length) do
      {:ok, chunk} = :gen_tcp.recv(socket, content_length - byte_size(body), 5_000)
      recv_body(socket, body <> chunk, content_length)
    end
  end

  test "current provider defaults to internal runtime" do
    assert Providers.current_provider() == :internal
    assert Providers.current_model() == "butler-internal-v1"
    assert Providers.fetch_adapter!(:internal) == Internal
  end

  test "available providers expose adapter metadata" do
    providers = Providers.available_providers()

    assert Enum.any?(providers, &(&1.id == :openai and &1.name == "OpenAI"))
    assert Enum.any?(providers, &(&1.id == :openrouter and &1.name == "OpenRouter"))
    assert Enum.any?(providers, &(&1.id == :xai and &1.capabilities.reasoning))

    assert Enum.any?(
             providers,
             &(&1.id == :internal and &1.capabilities.reasoning and &1.active?)
           )
  end

  test "OpenAI adapter sends a Responses API request and extracts text" do
    pid =
      start_supervised!(
        {TestHTTPServer,
         parent: self(),
         body: %{
           "output_text" => "OpenAI answered",
           "usage" => %{"input_tokens" => 12, "output_tokens" => 4}
         }}
      )

    assert_receive {:http_server_started, ^pid, port}

    assert {:ok, response} =
             OpenAI.chat(
               [%{role: :user, content: "Ping"}],
               %{
                 instructions: "System prompt",
                 provider_settings: %{
                   api_key: "test-key",
                   model: "gpt-test",
                   api_base: "http://127.0.0.1:#{port}/v1",
                   headers: [{"x-butler-test", "yes"}],
                   request_options: []
                 }
               }
             )

    assert response.content == "OpenAI answered"
    assert response.usage == %{"input_tokens" => 12, "output_tokens" => 4}

    assert_receive {:http_request, request}
    assert request.method == "POST"
    assert request.path == "/v1/responses"
    assert request.headers["authorization"] == "Bearer test-key"
    assert request.headers["x-butler-test"] == "yes"
    assert request.body["model"] == "gpt-test"
    assert request.body["instructions"] == "System prompt"
    assert request.body["store"] == false
    assert [%{"role" => "user", "content" => "Ping"}] = request.body["input"]
  end

  test "Anthropic adapter sends a Messages API request and normalizes usage" do
    pid =
      start_supervised!(
        {TestHTTPServer,
         parent: self(),
         body: %{
           "content" => [%{"type" => "text", "text" => "Anthropic answered"}],
           "usage" => %{"input_tokens" => 20, "output_tokens" => 7}
         }}
      )

    assert_receive {:http_server_started, ^pid, port}

    assert {:ok, response} =
             Anthropic.chat(
               [%{role: :user, content: "Ping"}],
               %{
                 instructions: "System prompt",
                 provider_settings: %{
                   api_key: "test-key",
                   model: "claude-test",
                   api_base: "http://127.0.0.1:#{port}/v1",
                   headers: [{"x-butler-test", "yes"}],
                   request_options: []
                 }
               }
             )

    assert response.content == "Anthropic answered"

    assert response.usage == %{
             "prompt_tokens" => 20,
             "completion_tokens" => 7,
             "total_tokens" => 27
           }

    assert_receive {:http_request, request}
    assert request.method == "POST"
    assert request.path == "/v1/messages"
    assert request.headers["x-api-key"] == "test-key"
    assert request.headers["anthropic-version"] == "2023-06-01"
    assert request.headers["x-butler-test"] == "yes"
    assert request.body["model"] == "claude-test"
    assert request.body["system"] == "System prompt"
    assert [%{"role" => "user", "content" => "Ping"}] = request.body["messages"]
  end

  test "OpenAI-compatible adapter sends a chat completions request" do
    pid =
      start_supervised!(
        {TestHTTPServer,
         parent: self(),
         body: %{
           "choices" => [%{"message" => %{"content" => "Compatible answered"}}],
           "usage" => %{"prompt_tokens" => 9, "completion_tokens" => 3}
         }}
      )

    assert_receive {:http_server_started, ^pid, port}

    assert {:ok, response} =
             OpenAICompatible.chat(
               [%{role: :user, content: "Ping"}],
               %{
                 instructions: "System prompt",
                 provider: %{requires_api_key: true},
                 provider_settings: %{
                   api_key: "test-key",
                   model: "compatible-test",
                   api_base: "http://127.0.0.1:#{port}/v1",
                   headers: [{"x-butler-test", "yes"}],
                   request_options: []
                 }
               }
             )

    assert response.content == "Compatible answered"
    assert response.usage == %{"prompt_tokens" => 9, "completion_tokens" => 3}

    assert_receive {:http_request, request}
    assert request.method == "POST"
    assert request.path == "/v1/chat/completions"
    assert request.headers["authorization"] == "Bearer test-key"
    assert request.headers["x-butler-test"] == "yes"
    assert request.body["model"] == "compatible-test"

    assert [
             %{"role" => "system", "content" => "System prompt"},
             %{"role" => "user", "content" => "Ping"}
           ] = request.body["messages"]
  end

  test "falls back to internal when openai is selected without an api key" do
    resolved = Providers.resolved_provider(provider: :openai)

    assert resolved.id == :internal
    assert resolved.warning =~ "OpenAI is not ready yet"
  end

  test "can disable automatic internal fallback for unready providers" do
    resolved =
      Providers.resolved_provider(
        provider: :openai,
        allow_internal_fallback: false
      )

    assert resolved.id == :openai
    refute resolved.ready?
    assert resolved.status.code == :missing_api_key
  end

  test "does not invent the internal provider when internal fallback is disabled" do
    resolved = Providers.resolved_provider(allow_internal_fallback: false, provider: nil)

    assert resolved.id == nil
    refute resolved.ready?
    assert resolved.status.code == :no_provider_selected
  end

  test "keeps openai selected when explicit credentials are provided" do
    resolved =
      Providers.resolved_provider(
        provider: :openai,
        model: "gpt-5.4-mini",
        provider_options: [api_key: "test-key"]
      )

    assert resolved.id == :openai
    assert resolved.ready?
    assert resolved.model == "gpt-5.4-mini"
  end

  test "accepts custom provider definitions with nested provider options" do
    resolved =
      Providers.resolved_provider(
        provider: :schoolgpu,
        providers: [
          schoolgpu: [
            name: "School GPU",
            adapter: OpenAICompatible,
            api_base: "http://localhost:8080/v1",
            default_model: "meta-llama/3.1-8b-instruct",
            api_key_env: "SCHOOLGPU_API_KEY"
          ]
        ],
        provider_options: [schoolgpu: [api_key: "local-key"]]
      )

    assert resolved.id == :schoolgpu
    assert resolved.name == "School GPU"
    assert resolved.model == "meta-llama/3.1-8b-instruct"
    assert resolved.api_base == "http://localhost:8080/v1"
    assert resolved.ready?
    assert resolved.adapter == OpenAICompatible
  end

  test "custom openai-compatible providers can be ready without an api key" do
    resolved =
      Providers.resolved_provider(
        provider: :local_ollama,
        providers: [
          local_ollama: [
            name: "Local Ollama",
            adapter: OpenAICompatible,
            api_base: "http://127.0.0.1:11434/v1",
            default_model: "llama3.2:1b",
            requires_api_key: false
          ]
        ]
      )

    assert resolved.id == :local_ollama
    assert resolved.ready?
    assert resolved.model == "llama3.2:1b"
  end

  test "ignores blank top-level env overrides when nested provider options supply the model" do
    original_model = System.get_env("BUTLER_MODEL")
    original_provider = System.get_env("BUTLER_PROVIDER")

    on_exit(fn ->
      restore_env("BUTLER_MODEL", original_model)
      restore_env("BUTLER_PROVIDER", original_provider)
    end)

    System.put_env("BUTLER_MODEL", "")
    System.put_env("BUTLER_PROVIDER", "")

    resolved =
      Providers.resolved_provider(
        provider: :xai,
        provider_options: [xai: [api_key: "test-key", model: "grok-4-1-fast"]]
      )

    assert resolved.id == :xai
    assert resolved.ready?
    assert resolved.model == "grok-4-1-fast"
  end

  defp restore_env(key, nil), do: System.delete_env(key)
  defp restore_env(key, value), do: System.put_env(key, value)
end
