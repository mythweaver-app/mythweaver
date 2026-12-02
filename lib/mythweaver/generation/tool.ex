defmodule Mythweaver.Generation.Tool do
  @moduledoc """
  One function a role-play reply may call while it is written (`Mythweaver.Generation.Tools`).

  `parameters` is a JSON Schema object with string keys (its `"required"` list is checked by
  `Mythweaver.Generation.Tools.run/4`); `run` does the work in the reply's `ctx` and returns a
  JSON-encodable map either way. A struct of its own rather than `Mythweaver.Assistant.Tool`:
  the assistant's `run` takes only a scope, and its `kind`/`summary`/`preview` drive approval
  cards chat tools do not have.
  """

  alias Mythweaver.Accounts.Scope
  alias Mythweaver.Characters.Character
  alias Mythweaver.Chats.Chat

  @enforce_keys [:name, :description, :parameters, :run]
  defstruct [:name, :description, :parameters, :run]

  @type ctx :: %{scope: Scope.t(), chat: Chat.t(), character: Character.t(), message_id: Ecto.UUID.t()}

  @type t :: %__MODULE__{
          name: String.t(),
          description: String.t(),
          parameters: map(),
          run: (ctx(), map() -> {:ok, map()} | {:error, map()})
        }

  @doc "The OpenAI `tools` entry for the tool."
  @spec wire(t()) :: map()
  def wire(%__MODULE__{} = tool) do
    %{
      "type" => "function",
      "function" => %{"name" => tool.name, "description" => tool.description, "parameters" => tool.parameters}
    }
  end
end
