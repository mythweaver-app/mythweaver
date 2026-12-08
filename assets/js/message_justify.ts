// Smart justification (`appearance.smart_justification`): Justif's Knuth–Plass layout for chat
// message bodies. The server renders `<ol id="messages" data-justify="true|false">`, and each body
// is `.chat-message-body > .markdown[data-streaming]`; the list's CSS justifies paragraphs natively,
// which is what a streaming body and any paragraph Justif declines keep. A finished body (`.markdown`
// root, `data-streaming="false"`) gets one controller over its `p`/`li`s.
//
// Justif rebuilds a paragraph's children and keeps a scan of them, so LiveView must never morph a
// managed body: `beforeElUpdated` hands the author DOM back first, and `patchEnd` re-justifies on
// the next frame. Like `katex.ts`, one module watches the whole document, with no hook on each
// body. The engine and each language's hyphenation patterns load as lazy chunks, the first time
// there is a body to justify.
import type { JustifyController, JustifyOptions, justify } from "justif";

type Engine = { justify: typeof justify; hyphenate: JustifyOptions["hyphenate"] };

// Loaded once, on the first finished body to justify; a type-only import above keeps it out of app.js.
let engine: Promise<Engine> | null = null;
// The engine chunk failed to load (offline, a deploy replaced the chunks): native fallback until reload.
let failed = false;

// The patterns for the app's language (`<html lang>`): one lazy chunk each. Any other language, or a
// pattern chunk that fails to load, is spacing only, since wrong-language hyphenation is worse than none.
function loadHyphenate(): Promise<JustifyOptions["hyphenate"]> {
  const patterns = (() => {
    switch (document.documentElement.lang.toLowerCase().split("-")[0]) {
      case "en":
        return import("justif/hyphenate/en-us").then((m) => m.hyphenateEnUS);
      case "de":
        return import("justif/hyphenate/de").then((m) => m.hyphenateDe);
      case "es":
        return import("justif/hyphenate/es").then((m) => m.hyphenateEs);
      default:
        return Promise.resolve(undefined);
    }
  })();
  return patterns.catch(() => undefined);
}

function load(): Promise<Engine> {
  engine ??= Promise.all([import("justif"), loadHyphenate()]).then(([m, hyphenate]) => ({
    justify: m.justify,
    hyphenate,
  }));
  return engine;
}

const ROOTS = "#messages .chat-message-body .markdown";
const PARAGRAPHS = "p, li";

// One controller per finished message body (`.markdown` root).
const controllers = new Map<HTMLElement, JustifyController>();
let scheduled = false;

const enabled = () => document.getElementById("messages")?.dataset.justify === "true";
const streaming = (root: HTMLElement) => root.dataset.streaming === "true";

function release(root: HTMLElement) {
  controllers.get(root)?.destroy();
  controllers.delete(root);
}

// LiveSocket `dom.onBeforeElUpdated`: a body about to be morphed gets its author DOM back first,
// so morphdom diffs server HTML against server HTML and Justif never keeps a stale scan.
export function beforeElUpdated(fromEl: Element) {
  if (fromEl instanceof HTMLElement && controllers.has(fromEl)) release(fromEl);
}

// LiveSocket `dom.onPatchEnd`: lay out on the next frame, after `katex.ts` (a MutationObserver
// microtask) has rendered math, and before that frame paints.
export function patchEnd() {
  if (scheduled) return;
  scheduled = true;
  requestAnimationFrame(sync);
}

function sync() {
  scheduled = false;
  const on = enabled();
  for (const root of controllers.keys()) {
    if (!on || !root.isConnected || streaming(root)) release(root);
  }
  if (!on || failed) return;
  const pending = [...document.querySelectorAll<HTMLElement>(ROOTS)].filter(
    (root) => !controllers.has(root) && !streaming(root),
  );
  if (pending.length === 0) return;
  load().then(
    ({ justify, hyphenate }) => {
      if (!enabled()) return;
      for (const root of pending) {
        // Re-checked: the chunk may have taken a while, and the row may have moved on.
        if (!root.isConnected || streaming(root) || controllers.has(root)) continue;
        controllers.set(root, justify(root.querySelectorAll(PARAGRAPHS), { hyphenate }));
      }
    },
    (error) => {
      failed = true;
      console.warn("justif failed to load; message text keeps native justification", error);
    },
  );
}
