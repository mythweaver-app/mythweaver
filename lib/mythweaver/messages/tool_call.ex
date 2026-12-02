defmodule Mythweaver.Messages.ToolCall do
  @moduledoc """
  One tool call a role-play reply made (`Mythweaver.Generation.Server`'s tool rounds), stored on the
  swipe it was written into (`MessageBody.tool_calls`).

  `call_id` is the provider's id for the call, `round` the tool round (1-based) that made it,
  `arguments` the decoded arguments (`%{}` when they did not decode) and `result` the map the model
  read back (`result_json/1`). `status` is `:running` only while the call runs; a row left `:running`
  was cut off. Nothing is cast: the server builds the structs.
  """

  use Ecto.Schema

  @primary_key false

  @type t :: %__MODULE__{}

  embedded_schema do
    field :call_id, :string
    field :name, :string
    field :arguments, :map, default: %{}
    field :status, Ecto.Enum, values: [:running, :succeeded, :failed]
    field :result, :map
    field :round, :integer
  end

  @doc "The result as the `tool` message content the model reads."
  @spec result_json(t()) :: String.t()
  def result_json(%__MODULE__{} = call), do: Jason.encode!(call.result || %{})

  @doc "Whether the call finished (succeeded or failed)."
  @spec terminal?(t()) :: boolean()
  def terminal?(%__MODULE__{status: status}), do: status in [:succeeded, :failed]
end
