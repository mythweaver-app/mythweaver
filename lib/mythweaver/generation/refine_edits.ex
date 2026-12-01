defmodule Mythweaver.Generation.RefineEdits do
  @moduledoc """
  Applies a refine's find-and-replace edits to the refined message's text.

  With its model's **Refine with edits** on, the stock Refine block asks for one block per change:

      <edit>
      <find>the exact passage to change</find>
      <replace>its new text</replace>
      </edit>

  An output holding `<edit>` is edits; any other output is a whole new message (a rewrite), which the
  block also allows when most of the message changes. Text outside the blocks is ignored.

  Edits apply in order to the evolving text. Each `find` (trimmed) is looked up from where the last
  edit ended, then over the whole text; an exact match first, then one that tolerates different
  whitespace and straight versus curly quotes. A `find` that matches nowhere (or is empty) fails and
  leaves the text unchanged; the others still apply. An empty `replace` deletes the passage and joins
  the whitespace around it: the longer of the two touching runs is kept, and a run left dangling at
  the text's start or end is dropped.

  Streaming: the whole output is rescanned on every delta. Only complete blocks (through `</edit>`)
  apply mid-stream; once the reply is done a last block missing its `</edit>` applies too. While the
  output could still turn out to start with `<edit>`, the result is `:pending`, so neither the tag
  nor a rewrite flashes up.
  """

  @type counts :: %{applied: non_neg_integer(), failed: non_neg_integer()}
  @type result :: :pending | {:rewrite, String.t()} | {:edits, String.t(), counts()}

  @tag "<edit>"
  @block ~r/<edit>\s*<find>(.*?)<\/find>\s*<replace>(.*?)<\/replace>\s*<\/edit>/s
  @final_block ~r/<edit>\s*<find>(.*?)<\/find>\s*<replace>(.*?)<\/replace>\s*(?:<\/edit>|\z)/s

  @doc """
  What `output` (a refine's generated text so far) makes of `source` (the refined message's text):
  `:pending` while it may still become edits, `{:rewrite, output}` for a whole new message, or
  `{:edits, text, counts}` with every complete edit applied. `done?` is true once the reply is
  complete; a finished output is never `:pending`.
  """
  @spec resolve(String.t(), String.t(), boolean()) :: result()
  def resolve(source, output, done?) do
    cond do
      String.contains?(output, @tag) -> apply_edits(source, output, done?)
      not done? and pending?(output) -> :pending
      true -> {:rewrite, output}
    end
  end

  defp pending?(output) do
    lead = String.trim_leading(output)
    lead != "" and String.starts_with?(@tag, lead)
  end

  defp apply_edits(source, output, done?) do
    {text, _cursor, counts} =
      if(done?, do: @final_block, else: @block)
      |> Regex.scan(output, capture: :all_but_first)
      |> Enum.reduce({source, 0, %{applied: 0, failed: 0}}, fn [find, replace], acc ->
        edit(acc, String.trim(find), String.trim(replace))
      end)

    {:edits, text, counts}
  end

  defp edit({text, cursor, counts}, "", _replace), do: {text, cursor, failed(counts)}

  defp edit({text, cursor, counts}, find, replace) do
    case locate(text, find, cursor) do
      nil ->
        {text, cursor, failed(counts)}

      {start, length} ->
        left = binary_part(text, 0, start)
        right = binary_part(text, start + length, byte_size(text) - start - length)
        {left, right} = if replace == "", do: join(left, right), else: {left <> replace, right}
        {left <> right, byte_size(left), %{counts | applied: counts.applied + 1}}
    end
  end

  defp failed(counts), do: %{counts | failed: counts.failed + 1}

  # The matched span of `find`'s first hit: exact from the cursor, exact anywhere, then the same two
  # with whitespace and quote differences tolerated.
  defp locate(text, find, cursor) do
    fuzzy = fuzzy(find)

    with :nomatch <- :binary.match(text, find, scope: {cursor, byte_size(text) - cursor}),
         :nomatch <- :binary.match(text, find),
         nil <- Regex.run(fuzzy, text, return: :index, offset: cursor),
         nil <- Regex.run(fuzzy, text, return: :index) do
      nil
    else
      {start, length} -> {start, length}
      [{start, length}] -> {start, length}
    end
  end

  defp fuzzy(find) do
    find
    |> String.split(~r/\s+/u, trim: true)
    |> Enum.map_join("\\s+", fn token ->
      token
      |> Regex.escape()
      |> String.replace(~r/["“”'‘’]/u, fn
        mark when mark in ["\"", "“", "”"] -> ~S(["“”])
        _mark -> ~S(['‘’])
      end)
    end)
    |> Regex.compile!("u")
  end

  # Joins the text around a deleted passage: the longer touching whitespace run stays, and one left
  # at the text's start or end goes. Returns the parts before and after the new cursor.
  defp join(left, right) do
    kept_left = String.trim_trailing(left)
    kept_right = String.trim_leading(right)

    cond do
      kept_left == "" ->
        {"", kept_right}

      kept_right == "" ->
        {kept_left, ""}

      true ->
        left_run = binary_part(left, byte_size(kept_left), byte_size(left) - byte_size(kept_left))
        right_run = binary_part(right, 0, byte_size(right) - byte_size(kept_right))
        run = if byte_size(right_run) > byte_size(left_run), do: right_run, else: left_run
        {kept_left <> run, kept_right}
    end
  end
end
