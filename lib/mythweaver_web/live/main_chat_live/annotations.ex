defmodule MythweaverWeb.MainChatLive.Annotations do
  @moduledoc """
  Rewrite notes on the chat's last character reply, for `MainChatLive`, which routes every name in
  `events/0` here (and handles `"rewrite_annotations"` itself). The popup and the notes panel are
  `MythweaverWeb.Chat.MessageAnnotations`; a passage is opened from the selection toolbar.

  State is the `:annotations` assign, held by this tab only and nil while nothing is pending:
  `%{message_id, body_id, opened_at, content, next_id, items, draft}`. `body_id` is the swipe and
  `content` its active text the passages were quoted from. A manual edit of that swipe (in place,
  or as a new edit swipe made after `opened_at`) keeps the notes whose passages it left untouched,
  shifted to the new text; any other change drops them. `items` (`%{id, quote, start, end, action,
  note}`) stay sorted by `start`; `start`/`end` are UTF-16 offsets into `content` (the markdown
  source), as `MythweaverWeb.Markdown`'s `data-o` runs count them. `draft` is the open popup or nil:
  `%{quote, start, end, form, error, item_id, action, seq, reselecting}`, where `item_id` is the item
  being edited (nil for a new note), `action` the one Save keeps (`:note` for a new note), `seq` is
  fresh on each open or edit and kept when the passage is re-picked (the client reloads the note
  only when it changes), and `reselecting` is true while the user picks a new passage for it.
  """
  use Gettext, backend: Mythweaver.Gettext

  import Phoenix.Component, only: [assign: 2, to_form: 2]
  import Phoenix.LiveView, only: [put_flash: 3]

  alias Mythweaver.Messages
  alias Mythweaver.Messages.Message
  alias Mythweaver.Messages.WordDiff
  alias MythweaverWeb.MainChatLive.MessageWindow

  @events ~w(open_annotation save_annotation close_annotation remove_annotation discard_annotations
             edit_annotation reselect_annotation retarget_annotation cancel_reselect_annotation)

  @actions %{
    "reject" => :reject,
    "emphasize" => :emphasize,
    "expand" => :expand,
    "shorten" => :shorten,
    "keep" => :keep
  }

  def events, do: @events

  defp still_generating do
    gettext_comment("Flash when the user acts on a message whose reply is still streaming.")
    dgettext("chat", "That message is still being generated.")
  end

  defp not_latest do
    gettext_comment("Flash when the user selects a passage of an older reply to annotate.")
    dgettext("chat", "Only the latest reply can be annotated.")
  end

  defp changed do
    gettext_comment("Flash when the annotated message was edited before the note was saved.")
    dgettext("chat", "The message changed; select the passage again.")
  end

  def handle_event(
        "open_annotation",
        %{"message_id" => id, "text" => text, "start" => s, "end" => e},
        %{assigns: %{selected_chat: %{} = chat}} = socket
      )
      when is_binary(id) and is_binary(text) do
    scope = socket.assigns.current_scope

    with {:ok, s} <- int(s),
         {:ok, e} <- int(e),
         true <- s >= 0 and s < e and String.trim(text) != "",
         %Message{} = message <- Messages.get_message(scope, id),
         true <- message.chat_id == chat.id and not message.draft and message.author_is_character do
      body = Message.active_body(message)
      content = body && body.content

      cond do
        Enum.any?(message.bodies, & &1.generating) ->
          {:noreply, put_flash(socket, :error, still_generating())}

        not Messages.last_message?(scope, message) ->
          {:noreply, put_flash(socket, :error, not_latest())}

        String.trim(content || "") == "" ->
          {:noreply, socket}

        true ->
          state =
            case socket.assigns.annotations do
              %{message_id: ^id, body_id: body_id, content: ^content} = state when body_id == body.id ->
                state

              _ ->
                %{
                  message_id: message.id,
                  body_id: body.id,
                  opened_at: DateTime.utc_now(),
                  content: content,
                  next_id: 1,
                  items: [],
                  draft: nil
                }
            end

          draft = %{
            quote: String.trim(text),
            start: s,
            end: e,
            form: to_form(%{"note" => ""}, as: :annotation),
            error: nil,
            item_id: nil,
            action: :note,
            seq: seq(),
            reselecting: false
          }

          {:noreply, assign(socket, annotations: %{state | draft: draft})}
      end
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event(
        "save_annotation",
        %{"annotation" => params},
        %{assigns: %{annotations: %{draft: %{}} = state}} = socket
      ) do
    note = params["note"] |> to_string() |> String.trim()
    note = if note != "", do: note
    message = Messages.get_message(socket.assigns.current_scope, state.message_id)

    cond do
      message == nil or Message.active_content(message) != state.content ->
        {:noreply,
         socket
         |> discard()
         |> put_flash(:error, changed())}

      params["action"] == "rewrite" ->
        cond do
          note != nil or state.draft.action != :note ->
            {:noreply, socket |> put_state(put_item(state, state.draft.action, note)) |> rewrite_later()}

          state.draft.item_id != nil ->
            {:noreply, put_error(socket, state, params, write_note_or_action())}

          state.items == [] ->
            {:noreply,
             put_error(
               socket,
               state,
               params,
               dpgettext("chat", "status: rewrite request error when no note was added", "Write a note first.")
             )}

          true ->
            {:noreply, socket |> put_state(%{state | draft: nil}) |> rewrite_later()}
        end

      true ->
        case save_action(state.draft, params["action"]) do
          :note when note == nil ->
            {:noreply, put_error(socket, state, params, write_note_or_action())}

          action ->
            {:noreply, put_state(socket, put_item(state, action, note))}
        end
    end
  end

  def handle_event("edit_annotation", %{"id" => id}, %{assigns: %{annotations: %{} = state}} = socket) do
    with {:ok, id} <- int(id),
         %{} = item <- Enum.find(state.items, &(&1.id == id)) do
      draft = %{
        quote: item.quote,
        start: item.start,
        end: item.end,
        form: to_form(%{"note" => item.note || ""}, as: :annotation),
        error: nil,
        item_id: item.id,
        action: item.action,
        seq: seq(),
        reselecting: false
      }

      {:noreply, put_state(socket, %{state | draft: draft})}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("reselect_annotation", _params, %{assigns: %{annotations: %{draft: %{} = draft} = state}} = socket),
    do: {:noreply, put_state(socket, %{state | draft: %{draft | reselecting: true}})}

  def handle_event(
        "cancel_reselect_annotation",
        _params,
        %{assigns: %{annotations: %{draft: %{} = draft} = state}} = socket
      ), do: {:noreply, put_state(socket, %{state | draft: %{draft | reselecting: false}})}

  # The message's content is not checked here: Save refuses a changed message.
  def handle_event(
        "retarget_annotation",
        %{"message_id" => id, "text" => text, "start" => s, "end" => e},
        %{assigns: %{annotations: %{message_id: id, draft: %{reselecting: true} = draft} = state}} = socket
      )
      when is_binary(text) do
    with {:ok, s} <- int(s),
         {:ok, e} <- int(e),
         true <- s >= 0 and s < e and String.trim(text) != "" do
      draft = %{draft | quote: String.trim(text), start: s, end: e, reselecting: false}
      {:noreply, put_state(socket, %{state | draft: draft})}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("close_annotation", _params, socket), do: {:noreply, close_draft(socket)}

  def handle_event("remove_annotation", %{"id" => id}, %{assigns: %{annotations: %{} = state}} = socket) do
    case int(id) do
      {:ok, id} ->
        draft = if !match?(%{item_id: ^id}, state.draft), do: state.draft
        {:noreply, put_state(socket, %{state | items: Enum.reject(state.items, &(&1.id == id)), draft: draft})}

      :error ->
        {:noreply, socket}
    end
  end

  def handle_event("discard_annotations", _params, socket), do: {:noreply, discard(socket)}

  # Nothing pending, no chat selected, or malformed params.
  def handle_event(event, _params, socket) when event in @events, do: {:noreply, socket}

  @doc "Forgets every note and repaints the message when it still exists."
  def discard(%{assigns: %{annotations: nil}} = socket), do: socket

  def discard(%{assigns: %{annotations: state}} = socket) do
    socket |> assign(annotations: nil) |> MessageWindow.restream_id(state.message_id)
  end

  @doc "Closes the popup, keeping the saved notes."
  def close_draft(%{assigns: %{annotations: %{} = state}} = socket),
    do: assign(socket, annotations: normalize(%{state | draft: nil}))

  def close_draft(socket), do: socket

  @doc "Forgets the notes when they are on `message_id`, without repainting: the caller does."
  def drop(%{assigns: %{annotations: %{message_id: message_id}}} = socket, message_id),
    do: assign(socket, annotations: nil)

  def drop(socket, _message_id), do: socket

  @doc """
  Brings the notes up to date with `message`: kept as they are while its active swipe and text are
  unchanged, remapped after a manual edit of that swipe, otherwise dropped.
  """
  def refresh(%{assigns: %{annotations: %{message_id: id} = state}} = socket, %Message{id: id} = message) do
    body = Message.active_body(message)

    cond do
      body == nil -> drop(socket, id)
      body.content == state.content and body.id == state.body_id -> socket
      manual_edit?(body, state) -> remap(socket, state, body)
      true -> drop(socket, id)
    end
  end

  def refresh(socket, _message), do: socket

  @doc """
  The rewrite instructions for `items` (in `start` order), followed by the composer's `general`
  text when it is not blank. Each passage is quoted and numbered, with its quick action's line and
  its note beneath it.
  """
  @spec instructions([map()], String.t() | nil) :: String.t()
  def instructions(items, general) do
    notes =
      items
      |> Enum.sort_by(& &1.start)
      |> Enum.with_index(1)
      |> Enum.map_join("\n\n", fn {item, n} ->
        "#{n}. \"#{item.quote}\"" <>
          if(item.action == :note, do: "", else: "\n   " <> action_line(item.action)) <>
          if(item.note, do: "\n   Note: " <> item.note, else: "")
      end)

    text = "Notes on passages of the message, each quoted from it:\n\n" <> notes

    case String.trim(general || "") do
      "" -> text
      general -> text <> "\n\nGeneral instructions:\n" <> general
    end
  end

  defp action_line(:reject), do: "Remove this passage entirely. Do not replace it with something similar."
  defp action_line(:emphasize), do: "Emphasize this passage: keep it and make it more prominent."
  defp action_line(:expand), do: "Expand this passage with more detail."
  defp action_line(:shorten), do: "Shorten this passage."
  defp action_line(:keep), do: "Keep this passage exactly as written."

  defp write_note_or_action, do: dgettext("chat", "Write a note, or pick a quick action.")

  # The Save button keeps the draft's action; a quick action sets it, and pressing the edited note's
  # own quick action again turns it back into a plain note (a new draft's `:note` is never one).
  defp save_action(draft, param) do
    case Map.fetch(@actions, to_string(param)) do
      {:ok, action} when action == draft.action -> :note
      {:ok, action} -> action
      :error -> draft.action
    end
  end

  # The draft becomes a new item, or replaces the one it edits, and the popup closes.
  defp put_item(%{draft: %{item_id: nil} = draft} = state, action, note) do
    item = %{id: state.next_id, quote: draft.quote, start: draft.start, end: draft.end, action: action, note: note}

    %{state | items: Enum.sort_by([item | state.items], & &1.start), next_id: state.next_id + 1, draft: nil}
  end

  defp put_item(%{draft: draft} = state, action, note) do
    items =
      Enum.map(state.items, fn
        %{id: id} = item when id == draft.item_id ->
          %{item | quote: draft.quote, start: draft.start, end: draft.end, action: action, note: note}

        item ->
          item
      end)

    %{state | items: Enum.sort_by(items, & &1.start), draft: nil}
  end

  defp seq, do: System.unique_integer([:positive, :monotonic])

  defp put_error(socket, state, params, error) do
    draft = %{state.draft | form: to_form(params, as: :annotation), error: error}
    assign(socket, annotations: %{state | draft: draft})
  end

  defp put_state(socket, state) do
    socket |> assign(annotations: normalize(state)) |> MessageWindow.restream_id(state.message_id)
  end

  # An in-place overwrite of the notes' swipe, or a new edit swipe made from it after they were opened.
  defp manual_edit?(%{generating: false} = body, state) do
    body.id == state.body_id or
      (body.origin == :edit and body.source_body_id == state.body_id and
         DateTime.compare(body.inserted_at, state.opened_at) != :lt)
  end

  defp manual_edit?(_body, _state), do: false

  # Drops the notes whose passage the edit touched and shifts the rest onto the new text.
  defp remap(socket, state, body) do
    spans = change_spans(state.content, body.content)

    items =
      for item <- state.items, not touched?(spans, item) do
        shift(spans, item)
      end

    # A draft editing a dropped item goes with it; one picking a new passage is retargeted anyway.
    draft =
      cond do
        state.draft == nil -> nil
        state.draft.item_id != nil and not Enum.any?(items, &(&1.id == state.draft.item_id)) -> nil
        state.draft.reselecting -> state.draft
        touched?(spans, state.draft) -> nil
        true -> shift(spans, state.draft)
      end

    put_state(socket, %{state | body_id: body.id, content: body.content, items: items, draft: draft})
  end

  # `{from, to, delta}` per change, in old-text UTF-16 units: a deletion spans what it removed, an
  # insertion is empty at its place; `delta` is its length change.
  defp change_spans(old, new) do
    {spans, _pos} =
      old
      |> WordDiff.diff(new)
      |> Enum.reduce({[], 0}, fn {op, chunk}, {spans, pos} ->
        len = utf16_length(chunk)

        case op do
          :eq -> {spans, pos + len}
          :del -> {[{pos, pos + len, -len} | spans], pos + len}
          :ins -> {[{pos, pos, len} | spans], pos}
        end
      end)

    spans
  end

  defp touched?(spans, %{start: s, end: e}) do
    Enum.any?(spans, fn
      {a, a, _} -> s < a and a < e
      {a, b, _} -> a < e and b > s
    end)
  end

  defp shift(spans, %{start: s} = passage) do
    delta =
      spans
      |> Enum.filter(fn {a, b, _} -> if a == b, do: a <= s, else: b <= s end)
      |> Enum.reduce(0, fn {_, _, d}, acc -> acc + d end)

    %{passage | start: s + delta, end: passage.end + delta}
  end

  defp utf16_length(chunk), do: chunk |> :unicode.characters_to_binary(:utf8, :utf16) |> byte_size() |> div(2)

  defp rewrite_later(socket) do
    send(self(), :rewrite_annotations)
    socket
  end

  defp normalize(%{items: [], draft: nil}), do: nil
  defp normalize(state), do: state

  defp int(n) when is_integer(n), do: {:ok, n}

  defp int(s) when is_binary(s) do
    case Integer.parse(s) do
      {n, ""} -> {:ok, n}
      _ -> :error
    end
  end

  defp int(_), do: :error
end
