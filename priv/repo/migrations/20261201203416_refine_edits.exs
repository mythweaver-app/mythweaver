defmodule Mythweaver.Repo.Migrations.RefineEdits do
  use Ecto.Migration

  # The stock Refine block before and after it learned find-and-replace edits (`anchors.refine.edits`).
  # Literal copies: a migration must not read `Prompts.Standard`, which moves on.
  @old ~S"""
  {% if anchors.refine %}This turn is an edit, not a new reply. Rewrite {{ anchors.character.name }}'s last message, shown below, applying the user's editing instructions and keeping everything they do not ask to change: the same voice, tense, point of view, formatting and length unless the instructions say otherwise. Ignore any earlier instruction to write the next reply, and do not continue the scene past the point where the message ends.

  Your entire response replaces the message as-is. Start directly with its first word. Do not acknowledge the request, explain or list your changes, label the text, or wrap it in brackets, quotation marks or tags.

  Editing instructions:
  <instructions>
  {{ anchors.refine.instructions }}
  </instructions>

  Message to rewrite:
  <message>
  {{ anchors.refine.text }}
  </message>{% endif %}
  """

  @new ~S"""
  {% if anchors.refine %}This turn is an edit, not a new reply. Rewrite {{ anchors.character.name }}'s last message, shown below, applying the user's editing instructions and keeping everything they do not ask to change: the same voice, tense, point of view, formatting and length unless the instructions say otherwise. Ignore any earlier instruction to write the next reply, and do not continue the scene past the point where the message ends.

  {% if anchors.refine.edits %}When the instructions change only some passages, answer with edits alone, one block per change, in the order the passages appear in the message:
  <edit>
  <find>the exact passage to change, copied from the message</find>
  <replace>its new text</replace>
  </edit>
  Copy each find passage word for word, just long enough to appear only once in the message. An empty replace deletes the passage. To add text, find the sentence next to where it goes and replace it with that sentence plus the new text. Write nothing outside the edit blocks.

  When the instructions change most of the message, write the whole new message instead, with no edit blocks. It replaces the message as-is: start directly with its first word, and do not acknowledge the request, explain your changes, label the text, or wrap it in brackets, quotation marks or tags.{% else %}Your entire response replaces the message as-is. Start directly with its first word. Do not acknowledge the request, explain or list your changes, label the text, or wrap it in brackets, quotation marks or tags.{% endif %}

  Editing instructions:
  <instructions>
  {{ anchors.refine.instructions }}
  </instructions>

  Message to rewrite:
  <message>
  {{ anchors.refine.text }}
  </message>{% endif %}
  """

  def up do
    alter table(:ai_models) do
      add :refine_edits, :boolean, default: true, null: false
    end

    flush()
    replace_stock(@old, @new)
  end

  def down do
    replace_stock(@new, @old)

    alter table(:ai_models) do
      remove :refine_edits
    end
  end

  # Only blocks still holding the stock text, untrimmed (preset imports) or trimmed (seeds); frozen
  # catalog mirrors keep theirs.
  defp replace_stock(from, to) do
    for {from, to} <- [{from, to}, {String.trim(from), String.trim(to)}] do
      repo().query!(
        "UPDATE prompt_blocks SET content = $2 WHERE content = $1 AND kind = 'template' AND frozen_listing_id IS NULL",
        [from, to]
      )
    end
  end
end
