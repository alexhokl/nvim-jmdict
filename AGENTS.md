# AGENTS.md

Compact context for agents working in this repo. Read before editing.

## Layout

Runtime code lives in `lua/nvim-jmdict.lua`, except the index builder:
`lua/nvim-jmdict/build.lua` (pure: no options or notifications) builds and
serializes the index, and `scripts/build_index.lua` runs it in a headless
`nvim --clean -l` worker. There is no `plugin/` autoload directory; the plugin only activates when the
user calls `require("nvim-jmdict").setup{}`.

The Lua module name contains a hyphen: `require("nvim-jmdict")`. Do not rename
without updating the loader.

## Dictionary format

The plugin reads a JMdict **JSON** file: a top-level array of entries
`{ id, kanji?: [{ text }], kana: [{ text, noKanji? }], sense: [{ partOfSpeech,
gloss: [{ lang, text, type? }], info?, xref? }] }`. The full file is about
56 MB / 219k entries; `vim.json.decode` handles it in about 350 ms.

Default dictionary path: `stdpath('data') .. "/jmdict.json"`.
Default cache path: `stdpath('cache') .. "/nvim-jmdict-index.json"`.

The cache is the compact index serialized as JSON:
`{ entries = { { h, pos, g = { gloss... } } }, keys = { [text] = { entry_idx... } } }`.
`h` is the headword (`研究（けんきゅう）`, or kana alone), `pos` the first sense's
part-of-speech tags, `g` every English gloss of every sense. `keys` covers all
kanji forms and kana readings. Entries without English glosses are dropped.
JSON was chosen over a `loadfile`-able Lua table to avoid Lua constant limits
on a table this size. The cache is mtime-invalidated against the source.

## Testing

Tests use the Nvim plugin test harness (`:help dev-test-plugin`); `Makefile`
is a verbatim copy of `contrib/plugin_test.mk` from Neovim master.

```sh
task test                                   # full suite (make test)
task test-file -- test/<spec>_spec.lua      # single file
make test TEST_FILE=test/<spec>_spec.lua TEST_FILTER=<name>
```

`make test` downloads the harness modules into `.deps/neovim/master`
(gitignored); remove `.deps/` to refresh them.

Specs are `test/*_spec.lua` and use `require("test.testutil")` (`t.describe`,
`t.it`, `t.eq`, ...) and `require("test.functional.testnvim")()` (`n.clear`,
`n.exec_lua`, `n.api`). Each test calls `n.clear()` for a fresh child Nvim
started with `--clean` and appends the repo to `runtimepath`; specs that need
`options` call `require("nvim-jmdict").setup()`. Plugin code runs in the child
through `n.exec_lua(fn, ...)`: pass data as arguments (no upvalues) and return
only serializable values.

Use `plugin._internal` (test-only surface). The fixture
`test/fixtures/jmdict_sample.json` is a small hand-written JMdict subset. To
drive the picker, replace `vim.ui.select` inside the child and record its
arguments; capture notifications with `_internal.set_notify`.

## Behaviour (agreed design)

- **Picker**: `vim.ui.select` always opens, even for a single entry; one row
  per entry formatted `headword [pos] gloss; gloss`. No row limit; id order.
- **Insertion**: chosen entry's glosses joined by `gloss_separator`, wrapped
  by `insert_format` (default `" (%s)"`), inserted after the word.
- **Normal mode**: longest-prefix match from the cursor character
  (`find_longest_prefix`), up to `max_prefix_length` characters. At each
  length, exact match first, then deinflection; longest length wins. Insert
  after the matched text as written in the buffer.
- **Visual mode**: exact selection (newlines stripped, trimmed), then
  deinflection (`find_entries`).
- **Deinflection**: `deinflect()` is ported from `../nvim-kanji-to-hiragana`;
  candidates are over-generated. Rules are chained breadth-first up to
  `MAX_DEINFLECT_DEPTH` (書けました → 書ける → 書く), because derived stems
  conjugate like Ichidan verbs. `deinflect_levels()` groups candidates by
  depth; `find_entries` unions the entries of every candidate at the
  shallowest depth that has any hit, so chained candidates never add picker
  rows to a word that resolves in fewer steps.

## Architecture quirks

- **Async picker (`vim.async`, Neovim 0.13+)**: handlers capture the
  insertion position *before* starting a task with `run(fn)`
  (`vim.async.run(fn):raise_on_error()`), in which `select_entry` awaits
  `vim.ui.select` and returns the text to insert. Handlers return that task
  so tests can `:wait()` on it. `ui_select` looks `vim.ui.select` up at call
  time so stubs and pickers installed later are used. Do not assume the
  cursor is still where it started.
- **Background index build**: `load_index` is async. A fresh cache is
  loaded synchronously (about 0.3 s); otherwise it awaits the worker via
  `vim.system`, then loads the cache the worker wrote (temp file + rename).
  A `vim.async.semaphore(1)` makes concurrent loads share one build. Await
  `vim.system` through `vim.schedule_wrap`: its callback runs in a fast
  event context, where `nvim_echo` and buffer edits fail (E5560).
- **Multibyte insertion math**: the `'>` mark gives the byte offset of the
  *first byte* of the last character; `insert_after_mark` skips the full UTF-8
  codepoint width. Retest with 1/2/3/4-byte characters if you touch it.
- **Error visibility**: errors go through `report_error()` →
  `nvim_echo(chunks, true, {})`, not `vim.notify` at ERROR level.

## Conventions

- 2-space indent, no trailing whitespace, double-quoted strings.
- `luac -p lua/nvim-jmdict.lua` for a quick syntax check before running the
  test suite.
