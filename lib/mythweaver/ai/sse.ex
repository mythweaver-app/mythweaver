defmodule Mythweaver.AI.SSE do
  @moduledoc """
  Incremental Server-Sent-Events decoder.

  HTTP chunks do not align with SSE frames (one TCP chunk may carry three frames, half a frame, or
  a single byte), so decoding is stateful: feed bytes in, get complete payloads out, keep the
  remainder for next time.

  Two fields are decoded: `data:` lines and comment lines (`:`). Comments carry nothing in the SSE
  spec, but some providers put status reports in them before the first token (BeaverNet's stream
  info), so they reach the caller, which decides what they mean. `id:`/`event:`/`retry:` lines are
  dropped rather than modeled.
  """

  defstruct buffer: ""

  @type t :: %__MODULE__{buffer: binary()}

  @doc "A decoder with an empty buffer."
  def new, do: %__MODULE__{}

  @doc """
  Feeds `chunk` in, returning `{items, decoder}`.

  `items` are tagged `{:data, payload}` or `{:comment, text}`, from every frame completed by this
  chunk, in order. Within a frame, each comment line yields one `{:comment, text}` (line order,
  the leading `:` and one optional space stripped), then the frame's `data:` lines yield one
  `{:data, payload}` (the leading `data:` and one optional space stripped, multi-line fields
  joined with `\\n` per the SSE spec). An incomplete trailing frame stays in the decoder.
  """
  def decode(%__MODULE__{buffer: buffer} = decoder, chunk) when is_binary(chunk) do
    # CRLF is normalized after joining the buffer and the chunk, so one split on "\n\n" handles both
    # llama.cpp's bare LF frames and the CRLF that OpenAI/Azure send, even when a `\r\n` pair is
    # split across two chunks.
    data = String.replace(buffer <> chunk, "\r\n", "\n")

    case String.split(data, "\n\n") do
      [remainder] ->
        {[], %{decoder | buffer: remainder}}

      frames ->
        {complete, [remainder]} = Enum.split(frames, -1)
        {Enum.flat_map(complete, &frame_items/1), %{decoder | buffer: remainder}}
    end
  end

  # A frame with neither a comment nor a `data:` line (an `event:`-only frame, the blank tail of a
  # trailing separator) yields nothing rather than an empty payload.
  defp frame_items(frame) do
    {comments, data} =
      frame
      |> String.split("\n")
      |> Enum.reduce({[], []}, &frame_line/2)

    comments = Enum.reverse(comments)

    case data do
      [] -> comments
      lines -> comments ++ [{:data, lines |> Enum.reverse() |> Enum.join("\n")}]
    end
  end

  defp frame_line("data:" <> rest, {comments, data}), do: {comments, [strip_one_space(rest) | data]}

  defp frame_line(":" <> rest, {comments, data}), do: {[{:comment, strip_one_space(rest)} | comments], data}

  defp frame_line(_other, acc), do: acc

  # Exactly one leading space, never `String.trim/1`: a token's text is legitimately " own" in the
  # live text-mode stream, and trimming would corrupt it.
  defp strip_one_space(" " <> rest), do: rest
  defp strip_one_space(rest), do: rest
end
