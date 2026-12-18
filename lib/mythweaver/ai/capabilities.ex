defmodule Mythweaver.AI.Capabilities do
  @moduledoc """
  The catalog of what an AI model can be declared to do: one entry per capability, naming the
  `Mythweaver.AI.Model` boolean that holds it, the model fields that only matter while it is on,
  and whether a capability check (`Mythweaver.AI.check_capabilities/4`) can probe it.
  """

  alias Mythweaver.AI.Model

  @type key :: :images | :files | :audio | :video | :tools | :thinking | :prefill | :refine_edits
  @type t :: %{key: key(), flag: atom(), options: [atom()], probe?: boolean()}

  @all [
    %{
      key: :images,
      flag: :supports_images,
      options: [:inline_image_limit, :image_detail, :caption_prompt_id],
      probe?: true
    },
    %{key: :files, flag: :supports_files, options: [], probe?: true},
    %{key: :audio, flag: :supports_audio, options: [:inline_audio_limit], probe?: true},
    %{key: :video, flag: :supports_video, options: [:inline_video_limit], probe?: true},
    %{key: :tools, flag: :supports_tools, options: [], probe?: true},
    %{key: :thinking, flag: :supports_thinking, options: [], probe?: true},
    %{key: :prefill, flag: :continue_prefill, options: [], probe?: true},
    %{key: :refine_edits, flag: :refine_edits, options: [], probe?: false}
  ]

  @doc "Every capability, in display order."
  @spec all() :: [t()]
  def all, do: @all

  @doc "The capability named `key` (an atom, or its string form), or nil."
  @spec get(atom() | String.t()) :: t() | nil
  def get(key) when is_atom(key), do: Enum.find(@all, &(&1.key == key))
  def get(key) when is_binary(key), do: Enum.find(@all, &(Atom.to_string(&1.key) == key))

  @doc "The keys a capability check can probe, in display order."
  @spec probe_keys() :: [key()]
  def probe_keys, do: for(%{probe?: true, key: key} <- @all, do: key)

  @doc "The stored check entry for `key` (`Model.capability_checks`), or nil."
  @spec check(Model.t(), key()) :: map() | nil
  def check(%Model{capability_checks: checks}, key) when is_map(checks) do
    case checks[Atom.to_string(key)] do
      %{} = entry -> entry
      _other -> nil
    end
  end

  def check(%Model{}, _key), do: nil

  @doc "How `key` fared in the model's last capability check, or nil when it was never checked."
  @spec check_status(Model.t(), key()) :: :passed | :failed | nil
  def check_status(%Model{} = model, key) do
    case check(model, key) do
      %{"status" => "passed"} -> :passed
      %{"status" => "failed"} -> :failed
      _other -> nil
    end
  end
end
