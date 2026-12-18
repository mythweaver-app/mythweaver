defmodule MythweaverWeb.AI.Capabilities do
  @moduledoc """
  The model form's Capabilities section and the dialog of its capability check.

  `capabilities_table/1` renders, inside the caller's `<.form>`, one row per capability the form
  has on (`Mythweaver.AI.Capabilities`), with that capability's options in the row, and an Add
  button per capability it lacks. Every flag posts from a hidden input, so it survives whether or
  not its row shows; the buttons push `add_capability`/`remove_capability`.

  `capability_check/1` is the check's modal: choose a connection and capabilities, watch each
  probe's result arrive, then pick which results to apply to the form. Its state is server-held;
  every control pushes an event and nothing here writes the form.
  """

  use MythweaverWeb, :html

  alias Mythweaver.AI.Capabilities
  alias Mythweaver.AI.Model
  alias Mythweaver.Format
  alias Mythweaver.Jobs
  alias MythweaverWeb.EnumLabels
  alias Phoenix.HTML.Form

  @icons ~w[image file-text audio-lines video wrench brain text-cursor-input replace]

  @doc "A capability's name."
  def label(:images), do: dpgettext("ai", "field label: AI model capability, reading images", "Images")
  def label(:files), do: dpgettext("ai", "field label: AI model capability, reading PDF files", "PDFs")
  def label(:audio), do: dpgettext("ai", "field label: AI model capability, hearing audio", "Audio")
  def label(:video), do: dpgettext("ai", "field label: AI model capability, watching video", "Video")
  def label(:tools), do: dpgettext("ai", "field label: AI model capability, calling tools", "Tools")

  def label(:thinking),
    do: dpgettext("ai", "field label: AI model capability, returning separate reasoning", "Thinking")

  def label(:prefill),
    do:
      dpgettext(
        "ai",
        "field label: AI model capability, continuing a message by assistant prefill",
        "Assistant prefill"
      )

  def label(:refine_edits),
    do: dpgettext("ai", "field label: AI model refines a message by find-and-replace edits", "Refine with edits")

  defp description(:images),
    do:
      dgettext(
        "ai",
        "The model reads images itself, so chat images are sent to it inline. Off, it reads them only as text descriptions written by a caption model."
      )

  defp description(:files),
    do: dgettext("ai", "PDFs are sent to the model as files. Off, it reads their extracted text.")

  defp description(:audio), do: dgettext("ai", "Audio clips are sent to the model. Off, it sees only [Audio: name].")

  defp description(:video),
    do:
      dgettext(
        "ai",
        "Video clips are sent to the model, every visible clip with every reply. Off, it sees only [Video: name]."
      )

  defp description(:tools),
    do:
      dgettext(
        "ai",
        "The model can call tools (functions). A chat-mode model with it may use tools in replies when tool calling is on, in Settings or the chat's own settings."
      )

  defp description(:thinking) do
    gettext_comment("%{reasoning_field} is the response field name, as code.")

    rich(
      dgettext(
        "ai",
        "The backend returns the model's reasoning in its own field (%{reasoning_field}), shown apart from the reply. For a model that thinks inline in its text, set the reasoning prefix and suffix instead.",
        reasoning_field: code("reasoning_content")
      )
    )
  end

  defp description(:prefill),
    do:
      dgettext(
        "ai",
        "Continue sends the unfinished message as a trailing assistant turn for the model to extend word for word, instead of instructing it to carry on. Chat models only, and the backend must continue a final assistant message (llama.cpp and Claude do)."
      )

  defp description(:refine_edits),
    do:
      dgettext(
        "ai",
        "Refine asks the model for find-and-replace edits and applies them to the message, instead of having it write the whole message again. Turn it off for a model that garbles the edits; it then rewrites the message in full."
      )

  defp icon(:images), do: "image"
  defp icon(:files), do: "file-text"
  defp icon(:audio), do: "audio-lines"
  defp icon(:video), do: "video"
  defp icon(:tools), do: "wrench"
  defp icon(:thinking), do: "brain"
  defp icon(:prefill), do: "text-cursor-input"
  defp icon(:refine_edits), do: "replace"

  defp on?(form, cap), do: Form.normalize_value("checkbox", form[cap.flag].value)

  defp image_detail_hint do
    gettext_comment(
      "%{low}, %{high} and %{auto} are the detail values in bold; %{not_sent} is the select's blank option, in italics."
    )

    rich(
      dgettext(
        "ai",
        "The detail hint OpenAI-style backends read with each image: %{low} is a fixed 85 tokens per image, %{high} reads fine detail for many more, %{auto} lets the backend choose. %{not_sent} leaves it out, for backends that reject it.",
        low: strong(dpgettext("ai", "option: image detail value named inside a sentence", "low")),
        high: strong(dpgettext("ai", "option: image detail value named inside a sentence", "high")),
        auto: strong(dpgettext("ai", "option: image detail value named inside a sentence", "auto")),
        not_sent: em(image_detail_prompt())
      )
    )
  end

  defp image_detail_prompt, do: dpgettext("ai", "option: image detail hint left out of requests", "Not sent")

  attr :model, :any, required: true, doc: "the saved `%Model{}`, or nil"
  attr :key, :atom, required: true

  @doc "A ✓ or ✕ for how the capability fared in the model's last check; nothing when unchecked."
  def check_icon(assigns) do
    assigns = assign(assigns, status: assigns.model && Capabilities.check_status(assigns.model, assigns.key))

    ~H"""
    <.lucide :if={@status == :passed} name="check" /><.lucide :if={@status == :failed} name="x" />
    """
  end

  attr :form, :any, required: true
  attr :model, :any, default: nil, doc: "the saved `%Model{}`, whose check marks the rows show; nil on a new form"
  attr :caption_prompt_options, :list, required: true
  attr :thinking_warning, :string, default: nil, doc: "the warning under the Thinking row, when it applies"
  attr :can_check?, :boolean, default: false

  def capabilities_table(assigns) do
    Iconex.hint(:lucide, @icons)

    {enabled, missing} = Enum.split_with(Capabilities.all(), &on?(assigns.form, &1))
    assigns = assign(assigns, enabled: enabled, missing: missing)

    ~H"""
    <%!-- `lower-bound="none"`: rows hold `<.input>` and `<.button>` roots, nested component roots. --%>
    <style :type={MythweaverWeb.ColocatedScopedCSS} lower-bound="none">
      div:scope {
        display: flex;
        flex-direction: column;
        gap: var(--size-2);
      }

      .capabilities-list {
        list-style: none;
        margin: 0;
        padding: 0;
        display: flex;
        flex-direction: column;
        gap: var(--size-2);
      }

      .capability-row {
        display: flex;
        flex-direction: column;
        gap: var(--size-2);
        border: 1px solid var(--border-grey);
        border-radius: var(--radius-2);
        padding: var(--size-2);
        background: var(--surface-2);
      }

      .capability-row-head {
        display: flex;
        align-items: center;
        gap: var(--size-2);
      }

      .capability-row-name {
        font-weight: var(--font-weight-6);
      }

      .capability-row-remove {
        margin-inline-start: auto;
      }

      .capability-mark {
        display: inline-flex;
      }

      .capability-mark--passed {
        color: var(--primary-accent);
      }

      .capability-mark--failed {
        color: var(--destructive);
      }

      .capability-row-description,
      .capabilities-legend,
      .capabilities-empty {
        margin: 0;
        font-size: 0.85rem;
        color: var(--muted-foreground);
      }

      .capability-row-warning {
        margin: 0;
        font-size: 0.85rem;
        color: var(--destructive);
      }

      .capability-row-options {
        display: flex;
        flex-wrap: wrap;
        gap: var(--size-3);
      }

      .capability-row-options > * {
        flex: 1 1 12rem;
      }

      .capabilities-add {
        display: flex;
        flex-wrap: wrap;
        align-items: center;
        gap: var(--size-2);
      }

      .capabilities-add-label {
        color: var(--muted-foreground);
        font-size: 0.85rem;
      }
    </style>
    <div id="ai-model-capabilities" class="capabilities">
      <.section_header>
        {dpgettext("ai", "heading: what an AI model can do", "Capabilities")}
        <:actions>
          <.button
            :if={@can_check?}
            id="ai-model-capability-check"
            size="sm"
            phx-click="open_capability_check"
          >
            <.lucide name="list-checks" />
            {dpgettext(
              "ai",
              "button: open the dialog that tests an AI model's capabilities",
              "Check capabilities"
            )}
          </.button>
        </:actions>
      </.section_header>
      <%!-- Always rendered, so a flag posts whether or not its row shows. --%>
      <input
        :for={cap <- Capabilities.all()}
        type="hidden"
        name={@form[cap.flag].name}
        id={"ai-model-form-#{cap.flag}"}
        value={to_string(on?(@form, cap))}
      />
      <p :if={@enabled == []} id="ai-model-capabilities-empty" class="capabilities-empty">
        {dpgettext("ai", "empty state: an AI model has no capabilities", "No capabilities added yet.")}
      </p>
      <ul :if={@enabled != []} id="ai-model-capabilities-list" class="capabilities-list">
        <li :for={cap <- @enabled} id={"ai-model-capability-#{cap.key}"} class="capability-row">
          <div class="capability-row-head">
            <.lucide name={icon(cap.key)} />
            <span class="capability-row-name">{label(cap.key)}</span>
            <.mark model={@model} key={cap.key} />
            <.button
              icon
              size="sm"
              class="capability-row-remove"
              id={"ai-model-capability-remove-#{cap.key}"}
              phx-click="remove_capability"
              phx-value-key={cap.key}
              aria-label={
                dpgettext("ai", "aria label: take a capability off an AI model", "Remove capability")
              }
            >
              <.lucide name="x" />
            </.button>
          </div>
          <p class="capability-row-description">{description(cap.key)}</p>
          <div :if={cap.options != []} class="capability-row-options">
            <.options key={cap.key} form={@form} caption_prompt_options={@caption_prompt_options} />
          </div>
          <p
            :if={cap.key == :thinking and @thinking_warning}
            id="ai-model-form-thinking-warning"
            class="capability-row-warning"
            role="status"
          >
            {@thinking_warning}
          </p>
        </li>
      </ul>
      <div :if={@missing != []} id="ai-model-capabilities-add" class="capabilities-add">
        <span class="capabilities-add-label">
          {dpgettext("ai", "heading: buttons adding a capability to an AI model", "Add")}
        </span>
        <.button
          :for={cap <- @missing}
          size="sm"
          id={"ai-model-capability-add-#{cap.key}"}
          phx-click="add_capability"
          phx-value-key={cap.key}
        >
          <.lucide name="plus" />
          {label(cap.key)}
        </.button>
      </div>
      <p class="capabilities-legend">
        {dgettext(
          "ai",
          "A check mark means the capability worked in a capability check, a cross that it didn't. No mark means it was not checked."
        )}
      </p>
    </div>
    """
  end

  attr :model, :any, required: true
  attr :key, :atom, required: true

  defp mark(assigns) do
    assigns = assign(assigns, mark: check_mark(assigns.model, assigns.key))

    ~H"""
    <span
      :if={@mark}
      id={"ai-model-capability-mark-#{@key}"}
      class={["capability-mark", "capability-mark--#{@mark.status}"]}
      title={@mark.title}
    >
      <.check_icon model={@model} key={@key} />
    </span>
    """
  end

  # The stored mark as `%{status:, title:}`; nil without a readable one.
  defp check_mark(%Model{} = model, key) do
    with status when status != nil <- Capabilities.check_status(model, key),
         %{"at" => at, "provider" => provider} when is_binary(at) <- Capabilities.check(model, key),
         {:ok, at, _offset} <- DateTime.from_iso8601(at) do
      date = Format.date(DateTime.to_date(at))

      title =
        case status do
          :passed ->
            dgettext("ai", "Worked in a check on %{connection_name}, %{date}.",
              connection_name: provider,
              date: date
            )

          :failed ->
            dgettext("ai", "Failed a check on %{connection_name}, %{date}.",
              connection_name: provider,
              date: date
            )
        end

      %{status: status, title: title}
    else
      _unreadable -> nil
    end
  end

  defp check_mark(_model, _key), do: nil

  attr :key, :atom, required: true
  attr :form, :any, required: true
  attr :caption_prompt_options, :list, required: true

  defp options(%{key: :images} = assigns) do
    ~H"""
    <.input
      field={@form[:inline_image_limit]}
      type="number"
      label={dgettext("ai", "Messages with images sent inline")}
      id="ai-model-form-inline_image_limit"
      min="0"
    >
      <:hint>
        {dgettext(
          "ai",
          "How many of the chat's newest messages with images send their images to the model, every image of each; older ones go as their descriptions, so a long chat does not re-send every picture. Empty sends them all."
        )}
      </:hint>
    </.input>
    <.input
      field={@form[:image_detail]}
      type="select"
      label={dpgettext("ai", "field label: image detail hint an AI model sends", "Image detail")}
      prompt={image_detail_prompt()}
      options={
        for detail <- [:low, :auto, :high],
            do: {EnumLabels.label(Model, :image_detail, detail), detail}
      }
      id="ai-model-form-image_detail"
    >
      <:hint>
        {image_detail_hint()}
      </:hint>
    </.input>
    <.input
      field={@form[:caption_prompt_id]}
      type="select"
      label={
        dpgettext(
          "ai",
          "field label: prompt an AI model follows to describe images",
          "Caption prompt"
        )
      }
      prompt={
        dpgettext(
          "ai",
          "option: the built-in caption instruction, no prompt chosen",
          "Built-in instruction"
        )
      }
      options={@caption_prompt_options}
      id="ai-model-form-caption_prompt_id"
    >
      <:hint>
        {dgettext(
          "ai",
          "The prompt this model follows when it describes an image for another model or an avatar. The built-in instruction asks for one short, objective paragraph."
        )}
      </:hint>
    </.input>
    """
  end

  defp options(%{key: :audio} = assigns) do
    ~H"""
    <.input
      field={@form[:inline_audio_limit]}
      type="number"
      min="0"
      label={dgettext("ai", "Messages with audio sent inline")}
      id="ai-model-form-inline_audio_limit"
    >
      <:hint>
        {dgettext(
          "ai",
          "How many of the chat's newest messages with audio send their clips to the model; older clips go as their descriptions. Empty sends them all."
        )}
      </:hint>
    </.input>
    """
  end

  defp options(%{key: :video} = assigns) do
    ~H"""
    <.input
      field={@form[:inline_video_limit]}
      type="number"
      min="0"
      label={dgettext("ai", "Messages with video sent inline")}
      id="ai-model-form-inline_video_limit"
    >
      <:hint>
        {dgettext(
          "ai",
          "How many of the chat's newest messages with video send their clips to the model; older clips go as their descriptions. Empty sends them all."
        )}
      </:hint>
    </.input>
    """
  end

  @doc "Whether a check row's result differs from what the form holds, so applying it changes the form."
  def changed?(%{result: %{status: status}, current: current}) when status in [:passed, :failed],
    do: status == :passed != current

  def changed?(_row), do: false

  attr :check, :map, required: true

  def capability_check(assigns) do
    Iconex.hint(:lucide, ~w[arrow-left undo-2])

    ~H"""
    <%!-- `lower-bound="none"`: the content lives inside `<.modal>`'s slot, a nested component root. --%>
    <style :type={MythweaverWeb.ColocatedScopedCSS} lower-bound="none">
      /* The wrapper is the slot root carrying this block's scope marker, so it must be `div:scope`. */
      div:scope {
        display: flex;
        flex-direction: column;
        gap: var(--size-3);
      }

      .cc-form {
        display: flex;
        flex-direction: column;
        gap: var(--size-3);
      }

      .cc-keys {
        border: 1px solid var(--border-grey);
        border-radius: var(--radius-2);
        padding: var(--size-2);
        display: flex;
        flex-wrap: wrap;
        gap: var(--size-2) var(--size-3);
      }

      .cc-keys legend {
        padding-inline: var(--size-1);
        color: var(--muted-foreground);
      }

      .cc-key {
        display: inline-flex;
        align-items: center;
        gap: var(--size-1);
      }

      .cc-note {
        margin: 0;
        color: var(--muted-foreground);
      }

      .cc-error {
        margin: 0;
        color: var(--destructive);
      }

      .cc-columns,
      .cc-row-grid {
        display: grid;
        grid-template-columns: 1fr auto 1fr;
        align-items: center;
        gap: var(--size-2);
      }

      .cc-columns {
        font-size: 0.8rem;
        font-weight: 600;
        color: var(--muted-foreground);
      }

      /* Holds the middle column open to the toggle's width so headers line up with cells. */
      .cc-columns-gap {
        inline-size: 2rem;
      }

      .cc-rows {
        list-style: none;
        margin: 0;
        padding: 0;
        display: flex;
        flex-direction: column;
        gap: var(--size-3);
      }

      .cc-row {
        display: flex;
        flex-direction: column;
        gap: var(--size-1);
      }

      .cc-row-label {
        font-size: 0.75rem;
        text-transform: uppercase;
        letter-spacing: 0.04em;
        color: var(--muted-foreground);
      }

      .cc-row-current,
      .cc-row-result {
        display: flex;
        flex-direction: column;
        gap: var(--size-1);
        min-inline-size: 0;
        border: 1px solid var(--border-grey);
        border-radius: var(--radius-2);
        padding: var(--size-2);
        background: var(--surface-2);
        overflow-wrap: anywhere;
      }

      .cc-row--applied .cc-row-current {
        border-color: var(--primary-accent);
      }

      .cc-row-was,
      .cc-row-result [data-status="pending"],
      .cc-row-result [data-status="inconclusive"] {
        color: var(--muted-foreground);
      }

      .cc-row-result [data-status="failed"] {
        color: var(--destructive);
      }

      .cc-footer {
        display: flex;
        justify-content: flex-end;
        gap: var(--size-2);
      }

      /* Phones: one column per row; each value labels itself instead of the column headers. */
      @media (--phone) {
        .cc-columns {
          display: none;
        }
        .cc-row-grid {
          grid-template-columns: minmax(0, 1fr) auto;
        }
        .cc-row-result {
          grid-column: 1 / -1;
        }
        .cc-row-current::before,
        .cc-row-result::before {
          content: attr(data-phone-label);
          color: var(--muted-foreground);
        }
      }
    </style>

    <.modal
      id="capability-check-modal"
      title={
        dpgettext("ai", "heading: dialog testing an AI model's capabilities", "Check capabilities")
      }
      on_cancel="close_capability_check"
      class="modal--wide"
    >
      <div class="cc">
        <%= cond do %>
          <% @check.links == [] -> %>
            <p id="capability-check-no-links" class="cc-note">
              {dgettext("ai", "Link this model to a connection you can edit first.")}
            </p>
            <div class="cc-footer">
              <.button id="capability-check-cancel" phx-click="close_capability_check">
                {cancel_label()}
              </.button>
            </div>
          <% @check.stage == :setup -> %>
            <.form
              for={%{}}
              as={:check}
              id="capability-check-form"
              class="cc-form"
              phx-change="capability_check_setup"
              phx-submit="run_capability_check"
            >
              <.input
                type="select"
                name="check[link_id]"
                id="capability-check-link"
                label={
                  dpgettext("ai", "field label: connection a capability check runs on", "Connection")
                }
                options={for link <- @check.links, do: {link.provider.name, link.id}}
                value={@check.link_id}
              />
              <fieldset class="cc-keys">
                <legend>
                  {dpgettext(
                    "ai",
                    "heading: capabilities a capability check will test",
                    "Capabilities"
                  )}
                </legend>
                <input type="hidden" name="check[keys][]" value="" />
                <label :for={key <- Capabilities.probe_keys()} class="cc-key">
                  <input
                    type="checkbox"
                    name="check[keys][]"
                    value={key}
                    id={"capability-check-key-#{key}"}
                    checked={key in @check.selected}
                  />
                  {label(key)}
                </label>
              </fieldset>
              <p class="cc-note">
                {dgettext(
                  "ai",
                  "Each checked capability sends one small request through this connection and bills its tokens."
                )}
              </p>
              <p :if={@check.error} id="capability-check-error" class="cc-error" role="status">
                {error_text(@check.error)}
              </p>
              <.form_actions>
                <.button id="capability-check-cancel" phx-click="close_capability_check">
                  {cancel_label()}
                </.button>
                <.button
                  type="submit"
                  variant="primary"
                  id="capability-check-run"
                  disabled={@check.selected == []}
                >
                  {dpgettext("ai", "button: start an AI model's capability check", "Run check")}
                </.button>
              </.form_actions>
            </.form>
          <% true -> %>
            <div class="cc-columns">
              <span>{dpgettext(
                "ai",
                "column header: the model form's capability values",
                "Model form"
              )}</span>
              <span class="cc-columns-gap"></span>
              <span>{dpgettext("ai", "column header: what a capability check found", "Check result")}</span>
            </div>
            <ol id="capability-check-rows" class="cc-rows">
              <li
                :for={row <- @check.rows}
                id={"capability-check-row-#{row.key}"}
                class={["cc-row", row.apply? && "cc-row--applied"]}
              >
                <span class="cc-row-label">{label(row.key)}</span>
                <div class="cc-row-grid">
                  <div
                    class="cc-row-current"
                    data-phone-label={
                      dpgettext(
                        "ai",
                        "field label: the model form's capability value, on phones",
                        "Model form: "
                      )
                    }
                  >
                    <span>{on_off(if row.apply?, do: not row.current, else: row.current)}</span>
                    <small :if={row.apply?} class="cc-row-was">
                      {dpgettext(
                        "ai",
                        "status: a capability's value before applying a capability check",
                        "Was %{previous_value}",
                        previous_value: on_off(row.current)
                      )}
                    </small>
                  </div>
                  <.button
                    icon
                    size="sm"
                    id={"capability-check-toggle-#{row.key}"}
                    phx-click="capability_check_toggle"
                    phx-value-key={row.key}
                    disabled={@check.stage != :results or not changed?(row)}
                    aria-label={
                      if row.apply?,
                        do:
                          dpgettext(
                            "ai",
                            "aria label: undo using the capability check's result for this capability",
                            "Keep current value"
                          ),
                        else:
                          dpgettext(
                            "ai",
                            "aria label: use the capability check's result for this capability",
                            "Use check result"
                          )
                    }
                  >
                    <.lucide name={if row.apply?, do: "undo-2", else: "arrow-left"} />
                  </.button>
                  <div
                    class="cc-row-result"
                    data-phone-label={
                      dpgettext(
                        "ai",
                        "field label: what a capability check found, on phones",
                        "Check result: "
                      )
                    }
                  >
                    <span :if={row.result == :pending} data-status="pending">
                      {dpgettext("ai", "progress: a capability is being checked", "Checking…")}
                    </span>
                    <span :if={row.result != :pending} data-status={row.result.status}>
                      {result_text(row.result)}
                    </span>
                  </div>
                </div>
              </li>
            </ol>
            <div class="cc-footer">
              <.button id="capability-check-cancel" phx-click="close_capability_check">
                {cancel_label()}
              </.button>
              <.button
                :if={@check.stage == :results}
                variant="primary"
                id="capability-check-apply"
                phx-click="apply_capability_check"
              >
                {dpgettext(
                  "ai",
                  "button: apply the chosen capability check results to the model form",
                  "Apply to form"
                )}
              </.button>
            </div>
        <% end %>
      </div>
    </.modal>
    """
  end

  defp cancel_label, do: dpgettext("ai", "button: close the capability check without applying", "Cancel")

  defp on_off(true), do: dpgettext("ai", "status: a capability is on in the model form", "On")
  defp on_off(false), do: dpgettext("ai", "status: a capability is off in the model form", "Off")

  defp result_text(%{reason: :answered}), do: dpgettext("ai", "status: a capability check passed", "It worked.")

  defp result_text(%{reason: :wrong_answer}),
    do: dgettext("ai", "The request was accepted, but the reply shows the model never got the attachment.")

  defp result_text(%{reason: :no_tool_call}), do: dgettext("ai", "The model replied without calling the tool.")
  defp result_text(%{reason: :no_reasoning}), do: dgettext("ai", "The reply carried no separate reasoning.")
  defp result_text(%{reason: :not_continued}), do: dgettext("ai", "The model did not continue the unfinished message.")
  defp result_text(%{reason: :bad_response}), do: dgettext("ai", "The connection answered with an error.")

  defp result_text(%{status: :failed, reason: {:http, status}}),
    do: dgettext("ai", "The connection refused the request (HTTP %{http_status}).", http_status: status)

  defp result_text(%{status: :inconclusive, reason: {:http, status}}),
    do:
      dgettext("ai", "The connection was busy or refused access (HTTP %{http_status}), so this was not checked.",
        http_status: status
      )

  defp result_text(%{reason: {:transport, message}}) do
    gettext_comment("%{error_detail} is the network error's own text, in English.")
    dgettext("ai", "The request did not complete (%{error_detail}), so this was not checked.", error_detail: message)
  end

  defp result_text(%{reason: {:stopped, reason}}) do
    gettext_comment("%{error_detail} is the job's own failure text, such as why it was stopped.")

    dgettext("ai", "The check did not finish (%{error_detail}), so this was not checked.",
      error_detail: Jobs.error_message(reason)
    )
  end

  defp error_text(:unauthorized), do: dgettext("ai", "You can't check this model on that connection.")
  defp error_text(:not_chat_model), do: dgettext("ai", "Only chat models can be checked.")

  defp error_text(:not_found),
    do: dpgettext("ai", "status: the checked AI model was deleted", "The model no longer exists.")

  defp error_text(:crashed), do: dpgettext("ai", "status: an AI model's capability check crashed", "The check crashed.")

  defp error_text(reason) do
    gettext_comment("%{error_detail} is the job's own failure text, such as an HTTP error or a timeout.")

    dgettext("ai", "The connection did not answer a plain test message (%{error_detail}), so nothing was checked.",
      error_detail: Jobs.error_message(reason)
    )
  end
end
