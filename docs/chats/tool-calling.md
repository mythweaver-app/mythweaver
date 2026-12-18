---
title: Tool calling
order: 6
description: Let characters roll dice, read and set chat variables, search lore and run your Tool scripts while they write a reply.
---

With tool calling on, a character's reply can call tools while it is being written: roll dice instead of making up a result, check or change the story's variables, look up a lore entry, or run one of your own **Model tool** scripts. Mythweaver runs each call, hands the result back to the model, and the model goes on writing the same reply.

## To turn tool calling on

1. Make sure the chat's model is a chat-mode model with the **Tools** capability. See [Models](../ai/models.md#capabilities).
2. Turn on **Let characters use tools** in **Settings** at `/settings`, under **Models** › **Tool calling**. This applies to every chat that uses your setting.
3. Or, for one chat only: open **Chat settings**, go to the **Replies** tab, set **Tool calling** to **On** (or **Off**), and select **Save**. **Use my setting** follows **Let characters use tools**.

Tools are offered only to new replies and regenerations. **Continue** and **Refine** never use tools, and neither do text-mode models.

## Built-in tools

| Tool | What it does |
| --- | --- |
| `roll_dice` | Rolls dice such as `1d20`, `2d6+3` or `d100` and returns the total. |
| `get_variable` | Reads one of the chat's variables, the values templates read as `vars`. See [Variables](../prompts/variables.md). |
| `set_variable` | Sets one of the chat's variables, or deletes it when the value is null. It never touches global variables. |
| `search_lore` | Searches the names, keywords and text of the enabled entries in the chat's lore books and returns up to 5 matches. Forced books, books whose content is hidden from you and books shared with you as runtime-only are never searched. |

Your **Model tool** scripts are offered next to these, under their script names. See [Tool scripts](../scripts/index.md#tool-scripts).

## Rounds

Each time the model calls tools is one round, and each round is one more request to the model. **Tool rounds per reply** (3 by default, up to 10) caps how many rounds one reply may make. After the last one, the model is asked once more with tools turned off, so the reply always ends in text.

A round runs at most 8 calls; the rest fail with an error the model reads. A result larger than 8,000 bytes also fails.

> [!NOTE]
> What a tool did stays done, even if the reply later fails or you stop it. A `set_variable` call keeps its value, and a script's changes stay.

## What a reply shows

A reply that used tools shows **Used N tools** above its text. Open it to see each call: the tool's name, the arguments the model sent and the result it got back. A call that failed is marked **Failed**; one that was cut off before it finished is marked **Interrupted**.

Later replies in the chat see the earlier tool calls and their results as part of the chat history, as long as tool calling is on for them. The reply's token counts and cost cover all of its rounds.
