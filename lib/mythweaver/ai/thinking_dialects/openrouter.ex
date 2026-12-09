defmodule Mythweaver.AI.ThinkingDialects.OpenRouter do
  @moduledoc """
  OpenRouter's unified `reasoning` object.

  OpenRouter maps a level the routed model does not support onto the nearest supported one itself,
  and `"none"` disables reasoning, so every level is sent verbatim as `effort`. A model's
  `thinking_tokens` goes out as `max_tokens` in place of the effort: OpenRouter takes one or the
  other, and derives an effort from `max_tokens` for effort-only models.
  """

  @behaviour Mythweaver.AI.Provider.ThinkingDialect

  use Gettext, backend: Mythweaver.Gettext

  alias Mythweaver.AI.SamplerParams

  @impl true
  def label, do: dpgettext("ai", "option: thinking dialect of an AI connection", "OpenRouter reasoning")

  @impl true
  def body(:none, _sampler), do: %{"reasoning" => %{"effort" => "none"}}

  def body(effort, sampler) do
    case SamplerParams.thinking_budget(sampler) do
      budget when is_integer(budget) -> %{"reasoning" => %{"max_tokens" => budget}}
      nil -> %{"reasoning" => %{"effort" => Atom.to_string(effort)}}
    end
  end
end
