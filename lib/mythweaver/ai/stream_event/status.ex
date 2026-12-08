defmodule Mythweaver.AI.StreamEvent.Status do
  @moduledoc """
  What the backend says it is doing before the first token. Optional; see
  `Mythweaver.AI.Provider.Adapter`, "Status contract".

    * `phase: :queued`: waiting in the provider's own line; `position` is the place in it, counting
      this request (1 = next).
    * `phase: :processing`: the provider reports it is reading the prompt; `position` is nil.
    * `text`: a free-form provider string shown verbatim (BeaverNet: the `<provider>/<model>`
      serving the request), or nil. Never translated.
  """

  @enforce_keys [:phase]
  defstruct [:phase, :position, :text]

  @type t :: %__MODULE__{
          phase: :queued | :processing,
          position: pos_integer() | nil,
          text: String.t() | nil
        }
end
