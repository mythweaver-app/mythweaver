defmodule Mythweaver.AI.SentenceCut do
  @moduledoc """
  Finds where sentences end in a reply, so a long reply can be cut back to a whole sentence.

  A sentence ends after `.`, `!`, `?` or `…`, plus any closers (quotes, brackets, and the `*`, `_`
  and `~` of role-play formatting), when whitespace follows. CJK text puts no space after a
  sentence, so `。`, `！` and `？` with their closers end one before any other character. Any line end
  after text also counts, because role-play lines often end in `*`. This is an approximation:
  `Mr.Smith` and `3.5` are not sentence ends, but `Mr. Smith` is.
  """

  # `ends/2`: the character after the end must confirm it, so a streaming caller never cuts at a
  # `.` that the next token turns into `...` or `.5`.
  @ends ~r/[.!?…]["'”’»)\]*_~]*(?=\s)|[。！？][」』）"'”’)\]]*(?=[^」』）"'”’)\]])|\S(?=\n)/u

  # `trim/1`: the text is final, so its end also confirms.
  @final_ends ~r/[.!?…]["'”’»)\]*_~]*(?=\s|\z)|[。！？][」』）"'”’)\]]*(?=[^」』）"'”’)\]]|\z)|\S(?=\n)/u

  @doc """
  The byte offsets at or after `from`, ascending, where a sentence ends, each confirmed by the
  character at it. Cutting `text` at one keeps the sentence and its closers.
  """
  @spec ends(binary(), non_neg_integer()) :: [non_neg_integer()]
  def ends(text, from) do
    for [{start, len}] <- Regex.scan(@ends, text, return: :index), start + len >= from, do: start + len
  end

  @doc """
  `text` cut back to its last sentence end, trailing whitespace dropped. Text that already ends a
  sentence, has no sentence end, or would cut to nothing is returned unchanged.
  """
  @spec trim(binary()) :: binary()
  def trim(text) do
    trimmed = String.trim_trailing(text)

    Regex.scan(@final_ends, trimmed, return: :index)
    |> List.last()
    |> case do
      [{start, len}] when start + len == byte_size(trimmed) ->
        text

      [{start, len}] ->
        cut = text |> binary_part(0, start + len) |> String.trim_trailing()
        if cut == "", do: text, else: cut

      nil ->
        text
    end
  end
end
