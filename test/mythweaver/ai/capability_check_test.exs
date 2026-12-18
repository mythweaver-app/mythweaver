defmodule Mythweaver.AI.CapabilityCheckTest do
  use ExUnit.Case, async: true

  alias Mythweaver.AI.Capabilities
  alias Mythweaver.AI.CapabilityCheck
  alias Mythweaver.AI.Completion
  alias Mythweaver.AI.Request

  defp verdict(key, fields), do: CapabilityCheck.verdict(key, {:ok, struct!(Completion, fields)})

  @passed %{status: :passed, reason: :answered}

  describe "verdict/2" do
    test "an attachment passes only when the reply shows the model read it" do
      assert verdict(:images, text: "It shows 4172.") == @passed
      assert verdict(:images, text: "I can't see an image") == %{status: :failed, reason: :wrong_answer}
      assert verdict(:video, text: "4172") == @passed
      assert verdict(:files, text: "Pineapple") == @passed
      assert verdict(:audio, text: "The word is PINEAPPLE.") == @passed
      assert verdict(:audio, text: "There is no audio.") == %{status: :failed, reason: :wrong_answer}
    end

    test "an answer cut off inside the reasoning still counts" do
      assert verdict(:images, text: "", reasoning: "The image shows 4172, so") == @passed
    end

    test "tools need a call to the offered tool" do
      assert verdict(:tools, tool_calls: [%{id: "1", name: "report_code", arguments: "{}"}]) == @passed
      assert verdict(:tools, text: "The code is 4172.") == %{status: :failed, reason: :no_tool_call}
    end

    test "thinking needs separate reasoning" do
      assert verdict(:thinking, text: "391", reasoning: "17 × 23 = 391") == @passed
      assert verdict(:thinking, text: "391", reasoning: nil) == %{status: :failed, reason: :no_reasoning}
      assert verdict(:thinking, text: "391", reasoning: "  ") == %{status: :failed, reason: :no_reasoning}
    end

    test "prefill needs the reply to carry on from the unfinished message" do
      assert verdict(:prefill, text: " 4 5 6") == @passed
      assert verdict(:prefill, text: "1 2 3 4 5 6") == %{status: :failed, reason: :not_continued}
      assert verdict(:prefill, text: nil) == %{status: :failed, reason: :not_continued}
    end

    test "a rejected request fails; a refused key, a busy backend or a dropped call is inconclusive" do
      assert CapabilityCheck.verdict(:images, {:error, {:http_error, 400, ""}}) ==
               %{status: :failed, reason: {:http, 400}}

      assert CapabilityCheck.verdict(:images, {:error, {:http_error, 429, ""}}) ==
               %{status: :inconclusive, reason: {:http, 429}}

      assert CapabilityCheck.verdict(:images, {:error, {:transport_error, "timeout"}}) ==
               %{status: :inconclusive, reason: {:transport, "timeout"}}

      assert CapabilityCheck.verdict(:images, {:error, {:stream_error, %{}}}) ==
               %{status: :failed, reason: :bad_response}
    end
  end

  describe "input/1" do
    test "every probed capability has a request" do
      for key <- Capabilities.probe_keys() do
        assert %{messages: [%Request.Message{role: :user} | _]} = CapabilityCheck.input(key)
      end
    end

    test "the document probe carries a PDF" do
      assert %{messages: [%{content: [_text, %Request.File{data: "%PDF" <> _}]}]} = CapabilityCheck.input(:files)
    end
  end
end
