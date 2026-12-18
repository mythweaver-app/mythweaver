defmodule Mythweaver.AI.CapabilityCheck do
  @moduledoc """
  The probes behind a capability check (`Mythweaver.AI.check_capabilities/4`): for each probed
  capability (`Mythweaver.AI.Capabilities.probe_keys/0`), the small request that exercises it and
  the judgment of what came back. It builds inputs and reads results; it sends nothing.

  A probe passes only when the reply shows the model used the part. Some backends accept an image
  part and silently drop it, so the image shows a number the model must read back. The attachments
  are the files under `priv/capability_probes/`, embedded at compile time.
  """

  alias Mythweaver.AI.Capabilities
  alias Mythweaver.AI.Completion
  alias Mythweaver.AI.Request.Audio
  alias Mythweaver.AI.Request.File, as: FilePart
  alias Mythweaver.AI.Request.Image
  alias Mythweaver.AI.Request.Message
  alias Mythweaver.AI.Request.Text
  alias Mythweaver.AI.Request.Video

  @type reason ::
          :answered
          | :wrong_answer
          | :no_tool_call
          | :no_reasoning
          | :not_continued
          | {:http, pos_integer()}
          | :bad_response
          | {:transport, String.t()}
          | {:stopped, term()}
  @type result :: %{status: :passed | :failed | :inconclusive, reason: reason()}

  probes = Path.expand("../../../priv/capability_probes", __DIR__)

  @external_resource Path.join(probes, "image.png")
  @external_resource Path.join(probes, "video.mp4")
  @external_resource Path.join(probes, "audio.mp3")
  @external_resource Path.join(probes, "document.pdf")

  # The image and video show "4172"; the audio says, and the PDF reads, "The code word is pineapple."
  @image File.read!(Path.join(probes, "image.png"))
  @video File.read!(Path.join(probes, "video.mp4"))
  @audio File.read!(Path.join(probes, "audio.mp3"))
  @pdf File.read!(Path.join(probes, "document.pdf"))

  @number "4172"
  @word "pineapple"
  @tool "report_code"

  # A 401/403 is about the key and a 408/429 about load: neither says anything about the capability.
  @inconclusive_statuses [401, 403, 408, 429]

  # The job queue's own stops (`Mythweaver.Jobs.error_message/1` explains each): a timeout, a
  # cancel, a spent budget or a vanished link says nothing about the capability either.
  @queue_stops [:no_tokens, :stalled, :timeout, :canceled, :quota_exceeded, :no_provider]

  @doc "The plain message sent first: a connection that cannot answer it can check nothing."
  @spec baseline_input() :: map()
  def baseline_input, do: %{messages: [%Message{role: :user, content: "Hi"}]}

  @doc "The `Mythweaver.AI` request input that exercises `key`."
  @spec input(Capabilities.key()) :: map()
  def input(:images),
    do:
      parts([
        %Text{text: "What number is shown in this image? Answer with just the number."},
        %Image{media_type: "image/png", data: @image, detail: nil}
      ])

  def input(:video),
    do:
      parts([
        %Text{text: "What number is shown in this video? Answer with just the number."},
        %Video{media_type: "video/mp4", data: @video}
      ])

  def input(:files),
    do:
      parts([
        %Text{text: "What is the code word in this document? Answer with just the word."},
        %FilePart{media_type: "application/pdf", filename: "probe.pdf", data: @pdf}
      ])

  def input(:audio),
    do:
      parts([
        %Text{text: "What is the code word spoken in this audio? Answer with just the word."},
        %Audio{format: "mp3", data: @audio}
      ])

  def input(:tools),
    do: %{
      messages: [%Message{role: :user, content: "Call the #{@tool} tool with the code #{@number}."}],
      tools: [
        %{
          "type" => "function",
          "function" => %{
            "name" => @tool,
            "description" => "Reports a code.",
            "parameters" => %{
              "type" => "object",
              "properties" => %{"code" => %{"type" => "string"}},
              "required" => ["code"]
            }
          }
        }
      ]
    }

  def input(:thinking),
    do: %{
      messages: [%Message{role: :user, content: "What is 17 times 23? Reason step by step, then give only the number."}]
    }

  def input(:prefill),
    do: %{
      messages: [
        %Message{role: :user, content: "Count from 1 to 6, digits separated by single spaces."},
        %Message{role: :assistant, content: "1 2 3"}
      ]
    }

  defp parts(content), do: %{messages: [%Message{role: :user, content: content}]}

  @doc """
  Judges the probe for `key` from its call's result. A rejected request fails the capability (the
  baseline already showed the connection answers). A refused key, a busy backend, a dropped
  connection or a stop by the job queue (`{:stopped, reason}`: no first token in time, a silent
  stream, a cancel) is `:inconclusive`.
  """
  @spec verdict(Capabilities.key(), {:ok, Completion.t()} | {:error, term()}) :: result()
  def verdict(key, {:ok, %Completion{} = completion}) do
    case judge(key, completion) do
      :ok -> %{status: :passed, reason: :answered}
      reason -> %{status: :failed, reason: reason}
    end
  end

  def verdict(_key, {:error, {:http_error, status, _body}}) when status in @inconclusive_statuses,
    do: %{status: :inconclusive, reason: {:http, status}}

  def verdict(_key, {:error, {:http_error, status, _body}}), do: %{status: :failed, reason: {:http, status}}

  def verdict(_key, {:error, {:transport_error, message}}),
    do: %{status: :inconclusive, reason: {:transport, to_string(message)}}

  def verdict(_key, {:error, reason}) when reason in @queue_stops,
    do: %{status: :inconclusive, reason: {:stopped, reason}}

  def verdict(_key, {:error, {:exception, _banner} = reason}), do: %{status: :inconclusive, reason: {:stopped, reason}}

  def verdict(_key, {:error, _reason}), do: %{status: :failed, reason: :bad_response}

  defp judge(key, completion) when key in [:images, :video], do: heard(completion, @number)
  defp judge(key, completion) when key in [:files, :audio], do: heard(completion, @word)

  defp judge(:tools, %Completion{tool_calls: calls}),
    do: if(Enum.any?(calls, &(&1.name == @tool)), do: :ok, else: :no_tool_call)

  defp judge(:thinking, %Completion{reasoning: reasoning}),
    do: if(is_binary(reasoning) and String.trim(reasoning) != "", do: :ok, else: :no_reasoning)

  defp judge(:prefill, %Completion{text: text}),
    do: if(String.starts_with?(String.trim_leading(text || ""), "4"), do: :ok, else: :not_continued)

  # A thinking model cut off by the token cap has its whole answer in the reasoning.
  defp heard(%Completion{text: text, reasoning: reasoning}, expected),
    do: if(String.contains?(String.downcase("#{text} #{reasoning}"), expected), do: :ok, else: :wrong_answer)
end
