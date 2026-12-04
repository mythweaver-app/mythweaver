defmodule MythweaverDocs do
  @moduledoc """
  The Mythweaver user documentation site: `docs/` (in the app's repository) rendered by Tableau.
  `MythweaverDocs.Content` loads and checks the Markdown, `MythweaverDocs.Extension` turns it into
  pages, and the layouts render them.
  """

  @doc """
  The site-relative URL of `permalink` under the configured base path (`""` locally,
  `"/mythweaver"` on GitHub Pages). Every internal href and src goes through it.
  """
  @spec path(String.t()) :: String.t()
  def path("/" <> _ = permalink), do: base_path() <> permalink

  @doc "The configured base path, without a trailing slash (`\"\"` for the root)."
  @spec base_path() :: String.t()
  def base_path, do: Application.fetch_env!(:tableau, :config)[:base_path] || ""

  @doc "The build's channel (`:release` at the site root, `:main` under `/main`), or `nil` locally."
  @spec channel() :: :release | :main | nil
  def channel, do: Application.get_env(:mythweaver_docs, :channel)

  @doc "The latest release's tag (e.g. `\"v0.1.0\"`) when a channel is set, else `nil`."
  @spec release() :: String.t() | nil
  def release, do: Application.get_env(:mythweaver_docs, :release)

  @doc "`permalink`'s URL in the given channel's build: the release at the site root, main under `/main`."
  @spec channel_path(:release | :main, String.t()) :: String.t()
  def channel_path(:release, "/" <> _ = permalink), do: root_path() <> permalink
  def channel_path(:main, "/" <> _ = permalink), do: root_path() <> "/main" <> permalink

  defp root_path, do: Application.fetch_env!(:mythweaver_docs, :root_path)
end
