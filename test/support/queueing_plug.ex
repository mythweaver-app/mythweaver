defmodule Mythweaver.QueueingPlug do
  @moduledoc """
  A real HTTP endpoint (served by Bandit in a test) that holds a request in a BeaverNet-style
  provider queue before answering: six stream-info queue comments 40 ms apart (positions 6 down to
  1), then one content delta and the end of the stream. `Req.Test` delivers a stub's chunks only
  after the plug returns, so it cannot model a wait between chunks; this can.
  """
  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    conn = Plug.Conn.send_chunked(conn, 200)

    conn =
      Enum.reduce(6..1//-1, conn, fn position, conn ->
        {:ok, conn} = Plug.Conn.chunk(conn, ~s(: {"type":"queue","position":#{position},"model":"beaver/gemma"}\n\n))
        Process.sleep(40)
        conn
      end)

    content = Jason.encode!(%{choices: [%{index: 0, delta: %{content: "Hi"}, finish_reason: nil}]})
    stop = Jason.encode!(%{choices: [%{index: 0, delta: %{}, finish_reason: "stop"}]})
    {:ok, conn} = Plug.Conn.chunk(conn, "data: " <> content <> "\n\ndata: " <> stop <> "\n\ndata: [DONE]\n\n")
    conn
  end
end
