defmodule Butler.StubServer do
  @moduledoc """
  An HTTP server that answers each request with the next scripted reply.

  A reply is a JSON body, or `{status, body}`. Each request is sent to the process
  that started the server as `{:request, %{path: path, headers: headers, body: body}}`.
  """

  def child_spec(replies) do
    test = self()

    %{id: make_ref(), start: {__MODULE__, :start_link, [replies, test]}}
  end

  def start_link(replies, test) do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listener)

    {:ok, pid} =
      Task.start_link(fn ->
        Enum.each(replies, &answer(listener, &1, test))
      end)

    :ok = :gen_tcp.controlling_process(listener, pid)
    send(test, {__MODULE__, pid, port})
    {:ok, pid}
  end

  def url(pid) do
    receive do
      {__MODULE__, ^pid, port} -> "http://127.0.0.1:#{port}"
    end
  end

  defp answer(listener, {status, body}, test) do
    {:ok, socket} = :gen_tcp.accept(listener)
    send(test, {:request, read_request(socket, "")})
    json = Jason.encode!(body)

    :gen_tcp.send(socket, [
      "HTTP/1.1 #{status} Stub\r\ncontent-type: application/json\r\nconnection: close\r\n",
      "content-length: #{byte_size(json)}\r\n\r\n",
      json
    ])

    :gen_tcp.close(socket)
  end

  defp answer(listener, body, test), do: answer(listener, {200, body}, test)

  defp read_request(socket, received) do
    with [head, body] <- String.split(received, "\r\n\r\n", parts: 2),
         [_match, length] <- Regex.run(~r/content-length: (\d+)/i, head),
         true <- byte_size(body) >= String.to_integer(length) do
      [request_line | header_lines] = String.split(head, "\r\n")
      [_method, path, _version] = String.split(request_line, " ")

      headers =
        Enum.map(header_lines, fn line ->
          [name, value] = String.split(line, ": ", parts: 2)
          {String.downcase(name), value}
        end)

      %{path: path, headers: headers, body: Jason.decode!(body)}
    else
      _incomplete ->
        {:ok, chunk} = :gen_tcp.recv(socket, 0, 5_000)
        read_request(socket, received <> chunk)
    end
  end
end
