defmodule Mythweaver.Generation.Tools do
  @moduledoc """
  The tools a role-play reply may call (`Mythweaver.Generation.Server`'s tool rounds): four
  built-ins (`roll_dice`, `get_variable`, `set_variable`, `search_lore`) plus the chat owner's
  `:tool` scripts (`Mythweaver.Scripts.list_tools/1`).

  Offered only for a new reply or a regeneration, by a `:chat` model with `supports_tools`, when
  the chat's `tool_calling` (or, at `:default`, the `generation.tool_calling` setting) is on.
  Descriptions and error results are English: the model reads them.
  """

  alias Mythweaver.Accounts.Scope
  alias Mythweaver.AI.Model
  alias Mythweaver.Assistant.Tools.Args
  alias Mythweaver.Chats.Chat
  alias Mythweaver.Generation.Tool
  alias Mythweaver.Lore
  alias Mythweaver.Messages.ToolCall
  alias Mythweaver.Scripts
  alias Mythweaver.Scripts.Command
  alias Mythweaver.Settings
  alias Mythweaver.Variables

  @max_result_bytes 8_000
  @max_calls_per_round 8
  @lore_results 5
  @lore_chars 1_500

  @doc "How many of one round's calls run; the rest fail."
  def max_calls_per_round, do: @max_calls_per_round

  @doc """
  The tools a reply of `mode` by `model` in `chat` is offered; `[]` when tool calling is off for it.
  Script tools only when `scope` is the chat's owner, the rule of `Mythweaver.Scripts.run/4`.
  """
  @spec offered(Scope.t(), Chat.t(), Model.t(), term()) :: [Tool.t()]
  def offered(%Scope{} = scope, %Chat{} = chat, %Model{} = model, mode) do
    if (mode == :new or match?({:swipe, _}, mode)) and model.completion_mode == :chat and model.supports_tools and
         enabled?(scope, chat),
       do: builtins() ++ script_tools(scope, chat),
       else: []
  end

  defp enabled?(scope, chat) do
    case chat.tool_calling do
      :on -> true
      :off -> false
      :default -> Settings.get(scope, "generation.tool_calling") == true
    end
  end

  defp script_tools(%Scope{user: %{id: id}}, %Chat{user_id: id} = chat) do
    for %{script: script, description: description, params: params} <- Scripts.list_tools(chat) do
      %Tool{
        name: script.name,
        description: description,
        parameters: Command.json_schema(params),
        run: fn ctx, args ->
          event = %{"character_id" => ctx.character.id, "message_id" => ctx.message_id}

          case Scripts.run_tool(ctx.scope, ctx.chat, script, params, args, event) do
            {:ok, result} -> {:ok, result}
            {:error, message} -> {:error, %{"error" => message}}
          end
        end
      }
    end
  end

  defp script_tools(_scope, _chat), do: []

  defp builtins do
    [
      %Tool{
        name: "roll_dice",
        description:
          "Roll dice for a chance outcome, such as an attack, a skill check or a coin flip. Use it instead of deciding a random result yourself.",
        parameters:
          object(%{"dice" => string("Dice notation [count]d<sides>[+/-modifier], e.g. 1d20, 2d6+3 or d100.")}, ["dice"]),
        run: &roll_dice/2
      },
      %Tool{
        name: "get_variable",
        description:
          "Read one of this chat's variables, the story state its templates read as vars, such as a score, an inventory or a flag.",
        parameters: object(%{"key" => string("The variable's name.")}, ["key"]),
        run: &get_variable/2
      },
      %Tool{
        name: "set_variable",
        description:
          "Store a value in one of this chat's variables so later replies can read it. A null value deletes the variable.",
        parameters:
          object(
            %{
              "key" => string("The variable's name."),
              "value" => %{
                "description" => "The new value: a string, number, boolean, list or object, or null to delete."
              }
            },
            ["key", "value"]
          ),
        run: &set_variable/2
      },
      %Tool{
        name: "search_lore",
        description:
          "Search this chat's lore books for entries about a name, place or topic when you need a detail the conversation does not give.",
        parameters: object(%{"query" => string("A name, place or topic to look up.")}, ["query"]),
        run: &search_lore/2
      }
    ]
  end

  defp object(properties, required), do: %{"type" => "object", "properties" => properties, "required" => required}
  defp string(description), do: %{"type" => "string", "description" => description}

  defp roll_dice(_ctx, %{"dice" => dice}) when is_binary(dice) do
    case Mythweaver.Dice.roll(String.trim(dice)) do
      {:ok, total} -> {:ok, %{"dice" => dice, "total" => total}}
      :error -> dice_error()
    end
  end

  defp roll_dice(_ctx, _args), do: dice_error()

  defp dice_error,
    do: {:error, %{"error" => "dice must look like 1d20, 2d6+3 or d100 (up to 999 dice of up to 9999 sides)"}}

  defp get_variable(ctx, %{"key" => key}) when is_binary(key),
    do: {:ok, %{"key" => key, "value" => Variables.values(ctx.chat.id).chat[key]}}

  defp get_variable(_ctx, _args), do: {:error, %{"error" => "key must be a string"}}

  defp set_variable(ctx, %{"key" => key} = args) when is_binary(key) do
    value = args["value"]

    case Variables.put_value(ctx.scope, ctx.chat.id, key, value) do
      :ok -> {:ok, %{"key" => key, "value" => value}}
      {:error, %Ecto.Changeset{} = changeset} -> {:error, Args.changeset_error(changeset)}
      {:error, :unauthorized} -> {:error, Args.error(:unauthorized)}
    end
  end

  defp set_variable(_ctx, _args), do: {:error, %{"error" => "key must be a string"}}

  defp search_lore(ctx, %{"query" => query}) when is_binary(query) do
    if String.trim(query) == "" do
      {:error, %{"error" => "query must not be blank"}}
    else
      entries =
        for entry <- Lore.search_entries_for_chat(ctx.chat, String.trim(query), @lore_results) do
          %{
            "name" => entry.name,
            "keywords" => entry.keywords,
            "content" => String.slice(entry.content || "", 0, @lore_chars)
          }
        end

      {:ok, %{"entries" => entries}}
    end
  end

  defp search_lore(_ctx, _args), do: {:error, %{"error" => "query must be a string"}}

  @doc """
  Runs one call the model made (`%{id:, name:, arguments:}`, `arguments` the raw JSON) in round
  `round` and returns its finished `ToolCall`. An unknown tool, arguments that are not a JSON
  object, a missing required argument or a result over #{@max_result_bytes} bytes fail the call.
  """
  @spec run([Tool.t()], Tool.ctx(), map(), pos_integer()) :: ToolCall.t()
  def run(tools, ctx, %{id: id, name: name, arguments: raw}, round) do
    {status, arguments, result} = outcome(tools, ctx, name, raw)
    {status, result} = cap(status, result)
    %ToolCall{call_id: id, name: name, arguments: arguments, status: status, result: result, round: round}
  end

  @doc "A call's arguments decoded, or `%{}` when they are not a JSON object."
  @spec decode_arguments(String.t() | nil) :: map()
  def decode_arguments(raw) do
    case decode(raw) do
      {:ok, args} when is_map(args) -> args
      _ -> %{}
    end
  end

  defp outcome(tools, ctx, name, raw) do
    case {Enum.find(tools, &(&1.name == name)), decode(raw)} do
      {nil, _} ->
        {:failed, decode_arguments(raw), %{"error" => "Unknown tool: #{name}"}}

      {_tool, {:ok, args}} when not is_map(args) ->
        {:failed, %{}, %{"error" => "Arguments were not valid JSON."}}

      {_tool, :error} ->
        {:failed, %{}, %{"error" => "Arguments were not valid JSON."}}

      {tool, {:ok, args}} ->
        # Absent, not nil: `set_variable`'s `"value": null` deletes.
        case Enum.find(tool.parameters["required"] || [], &(not Map.has_key?(args, &1))) do
          nil ->
            case tool.run.(ctx, args) do
              {:ok, result} -> {:succeeded, args, result}
              {:error, result} -> {:failed, args, result}
            end

          missing ->
            {:failed, args, %{"error" => "missing argument: #{missing}"}}
        end
    end
  end

  defp decode(raw) do
    if String.trim(raw || "") == "" do
      {:ok, %{}}
    else
      case Jason.decode(raw) do
        {:ok, args} -> {:ok, args}
        {:error, _} -> :error
      end
    end
  end

  defp cap(status, result) do
    size = byte_size(Jason.encode!(result))

    if size > @max_result_bytes,
      do: {:failed, %{"error" => "The result was too large: #{size} bytes, over the #{@max_result_bytes}-byte limit."}},
      else: {status, result}
  end
end
