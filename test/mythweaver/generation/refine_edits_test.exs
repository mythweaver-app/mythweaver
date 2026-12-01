defmodule Mythweaver.Generation.RefineEditsTest do
  use ExUnit.Case, async: true

  alias Mythweaver.Generation.RefineEdits

  defp block(find, replace), do: "<edit>\n<find>#{find}</find>\n<replace>#{replace}</replace>\n</edit>\n"

  test "an edit replaces its passage" do
    assert RefineEdits.resolve("The cat sat.", "<edit><find>cat</find><replace>dog</replace></edit>", true) ==
             {:edits, "The dog sat.", %{applied: 1, failed: 0}}
  end

  test "edits apply in order, each finding text after the one before" do
    source = "The cat sat. The cat slept."
    output = block("cat", "dog") <> block("The cat", "A bird")

    assert RefineEdits.resolve(source, output, true) ==
             {:edits, "The dog sat. A bird slept.", %{applied: 2, failed: 0}}
  end

  test "a find matches across whitespace and quote style differences" do
    source = ~s(Then she said "hi" and left.)
    output = block("she said  “hi”", "she whispered “hi”")

    assert RefineEdits.resolve(source, output, true) ==
             {:edits, "Then she whispered “hi” and left.", %{applied: 1, failed: 0}}
  end

  test "an unmatched find fails and leaves the text, while the others still apply" do
    output = block("nowhere", "x") <> block("cat", "dog")

    assert RefineEdits.resolve("The cat sat.", output, true) ==
             {:edits, "The dog sat.", %{applied: 1, failed: 1}}
  end

  test "an empty replace deletes the passage and joins the whitespace around it" do
    assert {:edits, "A\n\nC", _} = RefineEdits.resolve("A\n\nB\n\nC", block("B", ""), true)
    assert {:edits, "x. z", _} = RefineEdits.resolve("x. Y z", block("Y", ""), true)
    assert {:edits, "A", _} = RefineEdits.resolve("A\n\nB", block("B", ""), true)
    assert {:edits, "B", _} = RefineEdits.resolve("A\n\nB", block("A", ""), true)
  end

  test "a possible start of the tag is pending mid-stream and a rewrite once done" do
    assert RefineEdits.resolve("Text.", " <ed", false) == :pending
    assert RefineEdits.resolve("Text.", "<ed", true) == {:rewrite, "<ed"}
  end

  test "prose is a rewrite" do
    assert RefineEdits.resolve("Text.", "A new text.", false) == {:rewrite, "A new text."}
    assert RefineEdits.resolve("Text.", "A new text.", true) == {:rewrite, "A new text."}
  end

  test "a last block missing its closing tag applies only once the reply is done" do
    output = block("cat", "dog") <> "<edit><find>sat</find><replace>lay</replace>"

    assert RefineEdits.resolve("The cat sat.", output, false) ==
             {:edits, "The dog sat.", %{applied: 1, failed: 0}}

    assert RefineEdits.resolve("The cat sat.", output, true) ==
             {:edits, "The dog lay.", %{applied: 2, failed: 0}}
  end

  test "edits with no complete block leave the text as it is" do
    assert RefineEdits.resolve("The cat sat.", "<edit><find>ca", false) ==
             {:edits, "The cat sat.", %{applied: 0, failed: 0}}
  end
end
