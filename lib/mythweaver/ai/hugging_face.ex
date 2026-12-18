defmodule Mythweaver.AI.HuggingFace do
  @moduledoc """
  Hugging Face Hub access: repo-id parsing, the one HTTP helper every Hub request goes through, and
  the metadata lookup behind the model form's "Fill from Hugging Face".

  `lookup/1` reads only the model API, `config.json`, `generation_config.json` and, when the API
  carries no chat template, the repo's `chat_template.jinja`; never weights. GGUF/quant repos
  usually ship no tokenizer, so the lookup follows `cardData.base_model` to the repo that does. A
  repo whose own tokenizer needs remote code (Qwen4's `tiktoken.model`) may ship a standard copy in
  `tokenizer-compat/`; `tokenizer_paths/0` lists where a tokenizer is looked for.

  Capability flags are only ever proposed as `true`: a template without a `tools` marker is not
  evidence the model cannot call tools, so Hugging Face never proposes switching one off.
  """

  use Gettext, backend: Mythweaver.Gettext

  alias Mythweaver.AI.Model
  alias Mythweaver.AI.Provider.Adapter

  @hub "https://huggingface.co"
  @max_base_hops 3
  @reserved_prefixes ~w[datasets spaces models]
  @reasoning_pairs [{"<think>", "</think>"}, {"[THINK]", "[/THINK]"}, {"<thinking>", "</thinking>"}]
  @image_pipelines ~w[image-text-to-text image-to-text visual-question-answering]
  @sampler_keys [:temperature, :top_p, :top_k, :min_p, :repetition_penalty, :typical_p]
  # Where a repo keeps a `tokenizers`-format tokenizer and a Jinja chat template, in preference order.
  @tokenizer_paths ~w[tokenizer.json tokenizer-compat/tokenizer.json]
  @template_paths ~w[chat_template.jinja tokenizer-compat/chat_template.jinja]

  defp sampler_label(:temperature), do: dpgettext("ai", "field label: sampler temperature", "Temperature")
  defp sampler_label(:top_p), do: dpgettext("ai", "field label: sampler nucleus sampling cutoff", "Top P")
  defp sampler_label(:top_k), do: dpgettext("ai", "field label: sampler top-k cutoff", "Top K")
  defp sampler_label(:min_p), do: dpgettext("ai", "field label: sampler min-p cutoff", "Min P")

  defp sampler_label(:repetition_penalty),
    do: dpgettext("ai", "field label: sampler repetition penalty", "Repetition penalty")

  defp sampler_label(:typical_p), do: dpgettext("ai", "field label: sampler typical-p cutoff", "Typical P")

  @type metadata :: %{
          source: String.t(),
          repo: String.t(),
          tokenizer: String.t(),
          name: String.t(),
          completion_mode: :chat | :text,
          context_window: pos_integer() | nil,
          supports_images: true | nil,
          supports_tools: true | nil,
          supports_thinking: true | nil,
          reasoning_tags: {String.t(), String.t()} | nil,
          sampler: %{
            optional(:temperature | :top_p | :top_k | :min_p | :repetition_penalty | :typical_p) => number()
          }
        }

  @type lookup_error ::
          :invalid_repo
          | :not_on_hub
          | {:file_not_found, String.t()}
          | {:not_found, String.t()}
          | {:http_error, String.t(), pos_integer()}
          | {:transport_error, String.t()}
          | {:no_tokenizer, String.t()}
          | {:invalid_tokenizer, String.t()}
          | {:too_large, String.t()}
          | {:io_error, String.t()}

  @type row :: %{
          key: String.t(),
          label: String.t(),
          current: term(),
          hf: term(),
          apply?: boolean()
        }

  @doc "The `owner/name` shape of a Hugging Face repo id."
  @spec repo_format() :: Regex.t()
  def repo_format, do: ~r{\A[\w.\-]+/[\w.\-]+\z}

  @doc """
  Extracts `owner/name` from a repo id or a `huggingface.co`/`hf.co` model page URL (any subpath,
  query or fragment). A link to any other host, dataset and Space URLs (not models) and `.`/`..`
  segments (which would traverse the Hub URL the repo is interpolated into) return `:error`.
  """
  @spec parse_repo(String.t() | nil) :: {:ok, String.t()} | :error
  def parse_repo(input) when is_binary(input) do
    trimmed = String.trim(input)
    hub? = Regex.match?(~r{\A(https?://)?(www\.)?(huggingface|hf)\.co/}i, trimmed)

    rest =
      if hub?,
        do: String.replace(trimmed, ~r{\A(https?://)?(www\.)?(huggingface|hf)\.co/}i, ""),
        else: trimmed

    [path | _] = String.split(rest, ["?", "#"], parts: 2)

    case String.split(path, "/", trim: true) do
      _segments when not hub? and rest != path ->
        :error

      [owner, name] when not hub? and owner not in [".", ".."] and name not in [".", ".."] ->
        if Regex.match?(repo_format(), path), do: {:ok, path}, else: :error

      _segments when not hub? ->
        :error

      [first | _] when first in @reserved_prefixes ->
        :error

      [owner, name | _] when owner not in [".", ".."] and name not in [".", ".."] ->
        repo = owner <> "/" <> name
        if Regex.match?(repo_format(), repo), do: {:ok, repo}, else: :error

      _ ->
        :error
    end
  end

  def parse_repo(_input), do: :error

  @doc """
  The tokenizer source `input` names, as `Model.tokenizer` stores it: a direct link to a JSON file
  (`tokenizer_url/1`) kept as a link, else the repo id of a repo id or model page (`parse_repo/1`),
  else `input` unchanged.
  """
  @spec normalize_tokenizer(String.t()) :: String.t()
  def normalize_tokenizer(input) do
    with :error <- tokenizer_url(input),
         :error <- parse_repo(input) do
      input
    else
      {:ok, source} -> source
    end
  end

  @doc """
  `{:ok, url}` when `input` is an absolute `http(s)` link to a `.json` file, such as a
  `tokenizer.json` outside its repo's usual places or off the Hub entirely. A Hugging Face link must
  name a file in a model repo (`/owner/name/blob|resolve/<revision>/…/<file>.json`, no `.`/`..`
  segments, since it may carry the `HF_TOKEN`) and is rewritten to the file's raw download (`/blob/`
  → `/resolve/`, host `huggingface.co`, no query); `hf.co/…` without a scheme counts too. Any other
  link is kept as typed. `:error` for anything else, page links included.
  """
  @spec tokenizer_url(String.t() | nil) :: {:ok, String.t()} | :error
  def tokenizer_url(input) when is_binary(input) do
    # A Hub link pasted without its scheme (`hf.co/…`) is still a link; any other host needs one.
    trimmed = String.trim(input)
    trimmed = if Regex.match?(~r{\A(www\.)?(huggingface|hf)\.co/}i, trimmed), do: "https://" <> trimmed, else: trimmed
    uri = URI.parse(trimmed)

    cond do
      uri.scheme not in ["http", "https"] or uri.host in [nil, ""] ->
        :error

      not String.ends_with?(String.downcase(uri.path || ""), ".json") ->
        :error

      hub_host?(uri.host) ->
        case String.split(uri.path, "/", trim: true) do
          [owner, name, kind, _revision, _file | _rest] = segments
          when kind in ["blob", "resolve"] and owner not in @reserved_prefixes ->
            if Enum.any?(segments, &(&1 in [".", ".."])) or not Regex.match?(repo_format(), owner <> "/" <> name),
              do: :error,
              else: {:ok, URI.to_string(%URI{scheme: "https", host: "huggingface.co", path: hub_path(segments)})}

          _other ->
            :error
        end

      true ->
        {:ok, trimmed}
    end
  end

  def tokenizer_url(_input), do: :error

  defp hub_path([owner, name, _kind | rest]), do: "/" <> Enum.join([owner, name, "resolve" | rest], "/")

  @doc "Whether `url` points at the Hugging Face Hub, which `get/2` may send the `HF_TOKEN` to."
  @spec hub_url?(String.t()) :: boolean()
  def hub_url?(url), do: hub_host?(URI.parse(url).host)

  defp hub_host?(host) when is_binary(host),
    do: String.downcase(host) in ["huggingface.co", "www.huggingface.co", "hf.co", "www.hf.co"]

  defp hub_host?(_host), do: false

  @doc """
  GETs a Hub URL with the `HF_TOKEN` bearer (when set) and retries off. `:hf_req_options` merges
  last so tests can route every Hub request through one `Req.Test` stub.
  """
  @spec get(String.t(), keyword()) :: {:ok, Req.Response.t()} | {:error, Exception.t()}
  def get(url, opts) do
    Req.get(
      Keyword.merge(
        [url: url, headers: auth_headers(), user_agent: Adapter.user_agent(), retry: false] ++
          opts,
        Application.get_env(:mythweaver, :hf_req_options, [])
      )
    )
  end

  @doc """
  The repo paths a `tokenizer.json` may live at, in preference order: the root, then
  `tokenizer-compat/` (a standard copy shipped beside a tokenizer that needs remote code).
  """
  @spec tokenizer_paths() :: [String.t()]
  def tokenizer_paths, do: @tokenizer_paths

  @doc """
  Resolves the repo holding a tokenizer (`tokenizer_paths/0`, following `base_model`), loads it into
  the cache, and gathers every model setting the Hub exposes without downloading weights.

  A direct link to a tokenizer file (`tokenizer_url/1`) is loaded as given and stays the proposed
  tokenizer; the settings come from the Hub repo the link points into, and its base models, whether
  or not they ship a tokenizer of their own. A link off the Hub has no repo to read: `:not_on_hub`.

  Only the repo walk and the tokenizer load can fail the lookup; a failed `config.json` or
  `generation_config.json` request just leaves its fields unset.
  """
  @spec lookup(String.t()) :: {:ok, metadata()} | {:error, lookup_error()}
  def lookup(input) do
    case tokenizer_url(input) do
      {:ok, url} -> lookup_file(url)
      :error -> lookup_repo(input)
    end
  end

  defp lookup_repo(input) do
    with {:ok, repo} <- parse_or_error(input),
         {:ok, chain} <- chain(repo, repo, @max_base_hops, [], :require),
         {tokenizer_repo, _info} = List.last(chain),
         :ok <- ensure_tokenizer(tokenizer_repo, tokenizer_repo) do
      {:ok, metadata(repo, tokenizer_repo, tokenizer_repo, chain)}
    end
  end

  defp lookup_file(url) do
    with true <- hub_url?(url) || {:error, :not_on_hub},
         {:ok, repo} <- parse_or_error(url),
         {:ok, chain} <- chain(repo, repo, @max_base_hops, [], :any),
         :ok <- ensure_tokenizer(url, url) do
      {:ok, metadata(repo, repo, url, chain)}
    end
  end

  @doc """
  One comparison row per setting Hugging Face supplies, in form order. A row is pre-applied when
  the form's value is blank; the tokenizer row always is, since the user asked for it.
  """
  @spec compare(metadata(), Model.t()) :: [row()]
  def compare(meta, %Model{} = model) do
    sampler = model.sampler

    # An embedding or classifier model can't switch to a generating mode, so the fill never proposes one.
    mode_row =
      if model.completion_mode in [:embedding, :classifier],
        do: [],
        else: [
          {"completion_mode", dpgettext("ai", "field label: AI model completion mode", "Completion mode"),
           model.completion_mode, meta.completion_mode}
        ]

    fields =
      [
        {"tokenizer", dpgettext("ai", "field label: Hugging Face repo of an AI model's tokenizer", "Tokenizer"),
         model.tokenizer, meta.tokenizer},
        {"name", dpgettext("ai", "field label: display name of an AI model", "Name"), model.name, meta.name}
      ] ++
        mode_row ++
        [
          {"context_window",
           dpgettext("ai", "field label: how many tokens an AI model reads at once", "Context window"),
           model.context_window, meta.context_window},
          {"supports_images", dpgettext("ai", "field label: AI model reads images itself", "Supports images"),
           model.supports_images, meta.supports_images},
          {"supports_tools", dpgettext("ai", "field label: AI model can call tools", "Supports tools"),
           model.supports_tools, meta.supports_tools},
          {"supports_thinking",
           dpgettext("ai", "field label: AI model returns separate reasoning", "Separate reasoning"),
           model.supports_thinking, meta.supports_thinking},
          {"reasoning_tags", dpgettext("ai", "field label: tags that wrap an AI model's reasoning", "Reasoning tags"),
           Model.reasoning_tags(model), meta.reasoning_tags}
        ]

    samplers =
      for key <- @sampler_keys, Map.has_key?(meta.sampler, key) do
        {"sampler.#{key}", sampler_label(key), sampler && Map.get(sampler, key), meta.sampler[key]}
      end

    for {key, label, current, hf} <- fields ++ samplers, not is_nil(hf) do
      %{
        key: key,
        label: label,
        current: current,
        hf: hf,
        apply?: key == "tokenizer" or blank?(current)
      }
    end
  end

  @doc "Unset for the purpose of pre-applying: `nil`, `\"\"`, and a boolean's `false` default."
  @spec blank?(term()) :: boolean()
  def blank?(value), do: value in [nil, "", false]

  @doc "Whether the row's two sides display differently."
  @spec changed?(row()) :: boolean()
  def changed?(row), do: display(row.current) != display(row.hf)

  @doc "A value as the compare modal shows it."
  @spec display(term()) :: String.t()
  def display(nil), do: "—"
  def display(true), do: dpgettext("ai", "status: a Hugging Face comparison value is on", "Yes")
  def display(false), do: dpgettext("ai", "status: a Hugging Face comparison value is off", "No")
  def display({prefix, suffix}), do: "#{prefix} … #{suffix}"
  def display(value) when is_atom(value), do: Atom.to_string(value)
  def display(value) when is_number(value), do: Mythweaver.Format.number(value)
  def display(value) when is_binary(value), do: value

  @doc "A form-params patch (string keys and values, as the form posts) of applied, changed rows."
  @spec form_params([row()]) :: map()
  def form_params(rows) do
    for row <- rows, row.apply? and changed?(row), reduce: %{} do
      acc -> put_param(row, acc)
    end
  end

  defp put_param(%{key: "sampler." <> key, hf: value}, acc) do
    Map.update(acc, "sampler", %{key => to_string(value)}, &Map.put(&1, key, to_string(value)))
  end

  defp put_param(%{key: "reasoning_tags", hf: {prefix, suffix}}, acc) do
    Map.merge(acc, %{"reasoning_prefix" => prefix, "reasoning_suffix" => suffix})
  end

  defp put_param(%{key: key, hf: true}, acc), do: Map.put(acc, key, "true")
  defp put_param(%{key: key, hf: value}, acc) when is_atom(value), do: Map.put(acc, key, Atom.to_string(value))
  defp put_param(%{key: key, hf: value}, acc) when is_integer(value), do: Map.put(acc, key, Integer.to_string(value))
  defp put_param(%{key: key, hf: value}, acc), do: Map.put(acc, key, value)

  defp parse_or_error(input) do
    case parse_repo(input) do
      {:ok, repo} -> {:ok, repo}
      :error -> {:error, :invalid_repo}
    end
  end

  # `[{repo, info}, …]` from the input repo to the first one shipping a tokenizer. With `:any`, a
  # walk that finds none still returns the repos it read (a direct tokenizer link needs no repo file).
  defp chain(source, repo, hops, acc, need) do
    with {:ok, info} <- model_info(repo) do
      acc = [{repo, info} | acc]
      files = siblings(info)

      cond do
        Enum.any?(@tokenizer_paths, &(&1 in files)) ->
          {:ok, Enum.reverse(acc)}

        (base = base_model(info)) && hops > 0 && not List.keymember?(acc, base, 0) ->
          chain(source, base, hops - 1, acc, need)

        need == :any ->
          {:ok, Enum.reverse(acc)}

        true ->
          {:error, {:no_tokenizer, source}}
      end
    end
  end

  defp model_info(repo) do
    case get("#{@hub}/api/models/#{repo}", []) do
      {:ok, %{status: 200, body: body}} ->
        case json_map(body) do
          {:ok, map} -> {:ok, map}
          :error -> {:error, {:http_error, repo, 200}}
        end

      {:ok, %{status: status}} when status in [401, 404] ->
        {:error, {:not_found, repo}}

      {:ok, %{status: status}} ->
        {:error, {:http_error, repo, status}}

      {:error, exception} ->
        {:error, {:transport_error, Exception.message(exception)}}
    end
  end

  # A JSON file served with a non-JSON content type arrives as a binary.
  defp fetch_json(repo, file) do
    case get("#{@hub}/#{repo}/resolve/main/#{file}", []) do
      {:ok, %{status: 200, body: body}} -> json_map(body)
      _ -> :error
    end
  end

  defp json_map(body) when is_map(body), do: {:ok, body}

  defp json_map(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, map} when is_map(map) -> {:ok, map}
      _ -> :error
    end
  end

  defp json_map(_body), do: :error

  # `source` is what the tokenizer cache is keyed by (a repo id or a direct link); `shown` names it
  # in the error.
  defp ensure_tokenizer(source, shown) do
    case Mythweaver.Tokenizer.ensure(source) do
      {:ok, _tok} -> :ok
      {:error, :not_found} -> {:error, not_found(source, shown)}
      {:error, {:http_error, 401}} -> {:error, not_found(source, shown)}
      {:error, {:http_error, status}} -> {:error, {:http_error, shown, status}}
      {:error, {:transport_error, _message} = error} -> {:error, error}
      {:error, {:invalid_tokenizer, _reason}} -> {:error, {:invalid_tokenizer, shown}}
      {:error, :too_large} -> {:error, {:too_large, shown}}
      {:error, {:io_error, _reason}} -> {:error, {:io_error, shown}}
    end
  end

  defp not_found(source, shown) do
    if tokenizer_url(source) == :error, do: {:not_found, shown}, else: {:file_not_found, shown}
  end

  # `source` is the repo looked up, `repo` the one the tokenizer and name come from (a base model for a
  # quant), `tokenizer` what the form's Tokenizer field gets (that repo, or a direct link).
  defp metadata(source, repo, tokenizer, chain) do
    template = template(chain)
    reasoning_tags = Enum.find(@reasoning_pairs, &both_in?(&1, template))

    %{
      source: source,
      repo: repo,
      tokenizer: tokenizer,
      name: repo |> String.split("/") |> List.last(),
      completion_mode: if(template == "", do: :text, else: :chat),
      context_window: context_window(chain),
      supports_images: true_or_nil(Enum.any?(chain, &images?/1)),
      supports_tools: true_or_nil(Regex.match?(~r/\btools\b/, template)),
      supports_thinking:
        true_or_nil(reasoning_tags != nil or String.contains?(template, ["enable_thinking", "reasoning_content"])),
      reasoning_tags: reasoning_tags,
      sampler: sampler(chain)
    }
  end

  defp both_in?({prefix, suffix}, template),
    do: String.contains?(template, prefix) and String.contains?(template, suffix)

  defp true_or_nil(true), do: true
  defp true_or_nil(false), do: nil

  # The API's templates first; else the first repo's `chat_template.jinja`, which the API does not
  # expose when it sits outside the root (`tokenizer-compat/`).
  defp template(chain) do
    Enum.find_value(chain, fn {_repo, info} ->
      case repo_template(info) do
        "" -> nil
        template -> template
      end
    end) || jinja_template(chain)
  end

  defp jinja_template(chain) do
    Enum.find_value(chain, "", fn {repo, info} ->
      files = siblings(info)

      with path when is_binary(path) <- Enum.find(@template_paths, &(&1 in files)),
           {:ok, %{status: 200, body: body}} when is_binary(body) <-
             get("#{@hub}/#{repo}/resolve/main/#{path}", decode_body: false) do
        body
      else
        _ -> nil
      end
    end)
  end

  defp repo_template(info) do
    [
      info |> get_in(["config", "tokenizer_config", "chat_template"]) |> template_text(),
      info |> get_in(["config", "chat_template_jinja"]) |> template_text(),
      info |> get_in(["gguf", "chat_template"]) |> template_text()
    ]
    |> Enum.join()
  end

  defp template_text(text) when is_binary(text), do: text

  defp template_text(list) when is_list(list) do
    Enum.map_join(list, fn
      %{"template" => text} when is_binary(text) -> text
      _ -> ""
    end)
  end

  defp template_text(_other), do: ""

  defp images?({_repo, info}) do
    files = siblings(info)

    info["pipeline_tag"] in @image_pipelines or "preprocessor_config.json" in files or
      Enum.any?(files, &Regex.match?(~r/mmproj.*\.gguf\z/i, &1))
  end

  defp context_window(chain) do
    Enum.find_value(chain, fn {_repo, info} -> positive(get_in(info, ["gguf", "context_length"])) end) ||
      Enum.find_value(chain, fn {repo, info} ->
        with true <- "config.json" in siblings(info),
             {:ok, config} <- fetch_json(repo, "config.json") do
          positive(config["max_position_embeddings"]) ||
            positive(get_in(config, ["text_config", "max_position_embeddings"]))
        else
          _ -> nil
        end
      end)
  end

  defp positive(n) when is_integer(n) and n > 0, do: n
  defp positive(_other), do: nil

  defp sampler(chain) do
    with {repo, _info} <-
           Enum.find(chain, fn {_repo, info} -> "generation_config.json" in siblings(info) end),
         {:ok, config} <- fetch_json(repo, "generation_config.json"),
         false <- config["do_sample"] == false do
      for key <- @sampler_keys,
          value = config[Atom.to_string(key)],
          is_number(value),
          into: %{},
          do: {key, value}
    else
      _ -> %{}
    end
  end

  defp siblings(info) do
    for %{"rfilename" => name} <- info["siblings"] || [], is_binary(name), do: name
  end

  # `cardData` is free-form repo metadata: the candidate must parse as a repo before it is
  # interpolated into a token-bearing Hub URL and the cache filename.
  defp base_model(%{"cardData" => %{} = card}) do
    candidate =
      case card["base_model"] do
        base when is_binary(base) -> base
        list when is_list(list) -> Enum.find(list, &is_binary/1)
        _ -> nil
      end

    case parse_repo(candidate) do
      {:ok, repo} -> repo
      :error -> nil
    end
  end

  defp base_model(_info), do: nil

  defp auth_headers do
    case Application.get_env(:mythweaver, :hf_token) do
      token when is_binary(token) and token != "" -> [{"authorization", "Bearer " <> token}]
      _ -> []
    end
  end
end
