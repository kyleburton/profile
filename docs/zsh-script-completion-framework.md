# zsh script completion framework

This document specifies an annotation-driven tab-completion (and help)
framework for zsh dispatcher functions: a function like `kb` whose first
argument names a sub-command, whose sub-commands may have sub-commands, and so
on.  It is a standalone library and is **command-agnostic**.

- Library: `users/kburton/zsh/lib/annotated-completion.zsh`
- First user: `users/kburton/zsh/kb.zsh` (installed as the symlink `~/.zsh.d/kb`)


## 1. Goals

1. **Declarative first**: The common cases (a fixed word list, a nested
   sub-command tree, values pulled from a command's output) take one comment
   line each and no zsh completion code.
2. **Scales to custom**: Escape hatches (call a function, run a shell command,
   delegate to another command's completion) cover anything the declarative
   forms cannot.
3. **Co-located**: No separate completion files.  Annotations sit next to the
   function they describe.
4. **Single source of truth**: The same annotations drive both `<TAB>`
   completion and the `help` / `--help` text, so the two cannot drift.
5. **Fast enough for `<TAB>`**: Annotations are parsed once into in-memory
   tables.  Dynamic providers shell out only when used and must be local and
   cheap.
6. **Reusable**: The resolver knows nothing about any particular command.
   Several commands can register against one copy of the library.

### Non-goals

- Replacing zsh's `_arguments` / `_files` machinery.  We lean on it.
- Completing the arguments of the *tools* a script wraps (e.g. `docker`),
  except through an explicit `delegate:` spec.
- Generating the dispatcher itself.  Scripts keep their own `case` arms.
- Short-flag bundling (`-abc`), and options with more than one value.
- Bash support.


## 2. The library

`annotated-completion.zsh` contains the framework and nothing else.  A script
sources it at the top (relative to its own resolved location, so no extra
symlink is needed) and registers at the bottom:

```zsh
# users/kburton/zsh/kb.zsh
typeset -g KB_SRC=${${(%):-%x}:A}          # this file, symlinks resolved
source ${KB_SRC:h}/lib/annotated-completion.zsh
...
_ac_register kb --prefix '@cmd.' "$KB_SRC"
_ac_compdef kb
```

`${(%):-%x}` is the file currently being sourced.  It does not depend on the
`FUNCTION_ARGZERO` option the way `$0` does.

### API

| Call | Meaning |
| ---- | ------- |
| `_ac_register <command> [--prefix <prefix>] <source>...` | Register `<command>`. Annotations are read from the `<source>` files lazily on the first `<TAB>`. `--prefix` sets the annotation namespace (default `@cmd.`). Re-registering drops the old tables. |
| `_ac_compdef <command>...` | Run `compinit` if it has not run yet, then `compdef _ac_dispatch <command>`. |
| `_ac_usage_text <command> [<word>...]` | Print help for the deepest path the words name (sub-commands, aliases, usage, long-help, options). |
| `_ac_wants_help <command> "$@"` | If the args contain `-h` or `--help` (before `--`), print `_ac_usage_text` for them and succeed. A dispatcher calls it first: `_ac_wants_help kb "$@" && return 0`. |
| `_ac_complete_help` | Built-in `fn:` provider for a `help` sub-command. It offers the sub-commands of the path typed so far. |

Any number of commands may be registered.  All metadata is keyed by command, so
candidates never leak between registrations:

```zsh
# @demo.subcommands: greet version
# @demo.greet.complete.1: words:alice bob carol
# @demo.version.options: --json
# @demo.version.option.--fmt: words:short long

# @other.complete.1: words:one two
# @other.options: --loud

_ac_register demo  --prefix '@demo.'  "${${(%):-%x}:A}"
_ac_register other --prefix '@other.' "${${(%):-%x}:A}"
_ac_compdef demo other
```

```
demo <TAB>            -> greet  version
demo greet <TAB>      -> alice  bob  carol
demo version -<TAB>   -> --json  --fmt=  --help
other <TAB>           -> one  two          # no sub-commands: positionals of the root
```


## 3. Design principles

1. **The command path is the key**: Everything is addressed by a dotted path:
   `git`, `git.remote`, `git.remote.add`.  Sub-commands are deeper paths.  The
   empty path `""` is the command root.  There is no separate "leaf command"
   mode.  A command with no sub-commands is simply a root whose positionals are
   annotated.
2. **A path exists if anything is annotated at it**: Any annotation at `a.b.c`
   declares `a` under the root, `b` under `a`, and `c` under `a.b`.
   `subcommands:` adds names that have no other annotation.  `alias:` adds
   alternative spellings.
3. **Positional index is relative to the deepest path**: For
   `kb git remote add origin <TAB>`, the path is `git.remote.add` and `<TAB>`
   is positional **2** of that path.  Descending into a sub-command restarts
   the numbering, which mirrors how the `case` arms nest.
4. **Descent stops at the first positional**: Once a path has consumed a
   positional argument, later words are never treated as sub-commands.  A
   value that happens to look like a sub-command name stays a value.
5. **Flags are not positionals**: Words starting with `-` are skipped when
   counting.  So is the word after a flag that takes a value (one with an
   `option.<flag>` spec).  `--` ends flag processing.
6. **Specs are tiny and typed by prefix**: A completion *spec* is a short string
   like `words:open clone`, `files`, `run:<cmd>`, `fn:<fn>` or
   `delegate:docker`.
7. **Progressive disclosure**: A command needs only `short-help` lines to get
   sub-command completion with descriptions plus generated help.  Positional,
   dynamic and custom specs are opt-in per path.


## 4. Annotation grammar (reference)

Annotations are single-line comments, optionally indented:

```
# @<prefix><path>.<key>: <value>
# @<prefix><key>: <value>                 # bare key: the command root
```

The default prefix is `@cmd.`.  `<path>` is a dotted command path.  Segments
are sub-command names (`[a-z0-9-]+` by convention, e.g. `setup-code-signing`).
The parser splits the **key off the end** of the dotted name, because keys
themselves contain dots (`complete.1`, `option.--numprs`).  This means a
sub-command may even be called `complete` or `options`.

Exactly one space after the `:` is dropped.  Further leading whitespace is
kept, which preserves indentation in `long-help`.

| Key | Meaning | Repeats |
| --- | ------- | ------- |
| `short-help` | One-line description: the completion description and the help listing entry | append, space |
| `usage` | Argument synopsis shown in help, e.g. `<name> <repo-url>` | append, space |
| `long-help` | Free text shown by `<cmd> help <path>` / `--help` | append, **newline** |
| `subcommands` | Extra sub-command words for this path | union |
| `alias` | Alternative spellings of this path's last segment | union |
| `complete` | Spec for any positional of the path not covered by `complete.<N>` | append, space |
| `complete.<N>` | Spec for positional `N` (1-based) | append, space |
| `options` | Flags offered for this path | union |
| `option.<flag>` | Spec for `<flag>`'s value (also declares the flag, and marks it as taking a value) | append, space |
| `completer` | Function that takes over completion for the whole path | last wins |

### 4.1 `subcommands`

```
# @cmd.<path>.subcommands: word1 word2
# @cmd.subcommands: word1 word2              # sub-commands of the root
```

Use it for arms that have no other annotation (e.g. `docker stop-all`).

### 4.2 `complete` / `complete.<N>`: positional values

`complete.<N>` wins over `complete`.  `complete` alone is the catch-all for a
command that takes a variable-length tail of arguments.  If neither is declared
the resolver falls back to zsh's `_default` (files).  Write `complete: none` for
a command that takes no arguments.

### 4.3 `options` / `option.<flag>`: flags

```
# @cmd.<path>.options: --flag-a --flag-b       # boolean flags
# @cmd.<path>.option.--numprs: words:25 50 100 # a flag that takes a value
```

`<flag>` is written in full and without the `=`.  The value spec applies to
both `--flag=value` and `--flag value`.  Long flags that take a value are
offered as `--flag=` with no trailing space.  `--help` is always offered when
the current word starts with `-`.

### 4.4 `completer`: whole-path custom function

```
# @cmd.<path>.completer: __kb_complete_<name>
```

This is the escape hatch.  The function runs inside the completion widget with
the context variables listed in section 5.1, and is fully responsible for
calling `compadd` / `_describe`.

### 4.5 `alias`

```
# @cmd.ssh.set.alias: env          # `kb ssh env` == `kb ssh set`
```

Aliases resolve to their canonical name while the path is walked.  They are
offered (described as "alias for set") wherever the canonical name is offered.
The dispatcher's `case` arm must accept the alias too (`set|env)`).

### 4.6 Help text

`short-help`, `usage` and `long-help` feed `_ac_usage_text`:

```
$ kb help git
kb git  -  git helpers: clone into ~/code/<host>/<org>/<repo>, open GitHub pages

Repos live under ~/code/<host>/<org>/<repo>; ...

  kb git clone <repo-url>   clone a repo into ~/code/<host>/<org>/<repo> and cd into it
  kb git pr                 open the "new pull request" page for the current branch
  ...
  kb git pull               alias for pr
```

### 4.7 Multi-line values

A long value spans several lines by repeating the key.  Each repeat appends to
the value; the separator is given in the table above:

```zsh
# @cmd.nordvpn.switch.complete.1: run:/Applications/NordVPN.app/Contents/MacOS/NordVPN list-vpns
# @cmd.nordvpn.switch.complete.1: | awk 'NR>1 {print $2}'
```

These resolve to
`run:/Applications/NordVPN.app/Contents/MacOS/NordVPN list-vpns | awk 'NR>1 {print $2}'`.
Every line carries the full key, so no trailing `\` is needed.  A consequence:
a key accidentally declared twice also concatenates.


## 5. Completion spec language (reference)

A spec is one of the following.  `none`, `files` and `dirs` are reserved bare
words.  Anything else without a known `provider:` prefix is a word list.

| Spec | Meaning | Example |
| ---- | ------- | ------- |
| `words:<items>` | Static list | `words:open clone init` |
| `<items>` | Static list, shorthand | `start stop images ps` |
| `run:<shell>` | Run a command; one candidate per output line | `run:git branch --format='%(refname:short)'` |
| `fn:<name>` | Call a zsh function, which calls `compadd` / `_describe` itself | `fn:__kb_complete_git_open` |
| `files` / `files:<glob>` | Filesystem (optionally filtered) | `files:*.md` |
| `dirs` | Directories | `dirs` |
| `delegate:<cmd>` | Reuse `<cmd>`'s own completion | `delegate:docker` |
| `none` | Explicitly offer nothing | `none` |

### Descriptions

- **`words:` items** are split and unquoted with zsh rules (`${(Q)${(z)…}}`).
  An item `value:description` gets a description.  Quote an item to put spaces
  in its description: `words:alice bob 'carol:the third one'`.  To put a
  literal `:` in a value, escape it inside quotes: `'host\:80'`.
- **`run:` output**: `value<TAB>description` gives a description.  A line
  without a tab is the value as-is, colons included (`host:80` is safe).

### `run:`

The rest of the value is `eval`ed in the user's shell (current directory,
functions available), with stderr discarded.  It runs on **every** `<TAB>` that
reaches it, so it must be local and fast: `ls`, `git branch`, one `awk`, a
shell function.  Never use it for network calls (`gh repo list`); it would
freeze the prompt.  Prefer a named function (`run:__kb_ssh_envs`) when the
same list is also needed by the command itself.

### `delegate:<cmd>`

Rewrites the completion context as if the words after the current path had been
typed after `<cmd>`, then calls zsh's `_normal`:

```zsh
words=( <cmd> "${(@)words[_ac_argstart,-1]}" )
(( CURRENT = CURRENT - _ac_argstart + 2 ))
_normal
```

`_normal` falls back to default (file) completion when `<cmd>` has none.  Once a
delegated path has a positional, or the current word is a flag, everything is
handed to the delegate, so the tool's own flags complete.  At position 1 the
path's own sub-commands are offered alongside the delegate's candidates
(`kb docker <TAB>` shows `stop-all` *and* docker's sub-commands).

### 5.1 Context for `fn:` and `completer:` functions

zsh locals are dynamically scoped, so these are visible to the called function:

| Variable | Meaning |
| -------- | ------- |
| `_ac_cmd` | The registered command name |
| `_ac_path` | Resolved dotted path (`""` for the root) |
| `_ac_pos` | The positional index being completed (1-based) |
| `_ac_argstart` | Index in `words` of the first word after the path |

Plus the usual `words`, `CURRENT`, `PREFIX`, etc.


## 6. Resolution algorithm

`_ac_dispatch` runs on every `<TAB>` for a registered command.  The command is
`$service` (falling back to `words[1]`).  `CURRENT` is the index of the word
being completed.

```
0. _ac_ensure cmd                       # build tables if never built or a source's mtime changed

1. Walk words[2 .. CURRENT-1]:
     path := ""; pos := 0; argstart := 2
     for each word w at index i:
       if w == "--":                         flags end; continue
       if w is a flag (-?*):
         if w has no "=" and option.<w> has a spec for path:
           if i+1 == CURRENT: pending := w   # completing its value
           skip w and the next word; continue
         continue
       if pos == 0 and is_sub(path, w):      # canonical name or alias
         path := path "." canonical(w); argstart := i+1
       else:
         pos := pos + 1

2. If completer[path]:                       run it; return
3. If complete[path] is delegate: and (pos > 0 or current word is a flag):
                                             delegate; return
4. If pending:                               apply option.<pending>; return
5. If current word starts with "-":
     contains "=":  strip "--flag=" (compset -P), apply option.<flag>
     else:          offer options[path] + --help
     return
6. If pos == 0 and path has sub-commands:
     offer sub-commands (descriptions from short-help) and aliases
     also apply spec_for(path, 1) if declared     # e.g. delegate alongside
     return
7. spec_for(path, pos+1)                         # complete.<N>, else complete
     declared:  apply it
     else:      _default
```

### Worked trace

```
kb git remote add origin <TAB>
words: kb git remote add origin ''      CURRENT=6

i=2 git     sub of ""          -> path=git
i=3 remote  sub of git         -> path=git.remote
i=4 add     sub of git.remote  -> path=git.remote.add, argstart=5
i=5 origin  not a sub          -> pos=1
step 7: spec_for(git.remote.add, 2) -> complete.2, else complete -> none
```

```
kb git pulls modifies --numprs 50 src/<TAB>      (hypothetical)
--numprs has an option spec -> it and "50" are skipped; pos stays 0
step 6/7: spec_for(git.pulls.modifies, 1) -> files
```


## 7. Worked example: `kb`

`kb.zsh` is the first user.  It also absorbed the former `rclone` (now
`kb git ...`) and `rssh` (now `kb ssh ...`) helpers.

### 7.1 Top level: just `short-help`

```zsh
# @cmd.agent.short-help: run claude (local agent) in the current directory
# @cmd.agent.complete: none
# @cmd.help.short-help: show help for a command
# @cmd.help.usage: [<command>...]
# @cmd.help.complete: fn:_ac_complete_help
```

```
$ kb <TAB>
agent   -- run claude (local agent) in the current directory
edit    -- edit kb in $EDITOR, then reload
git     -- git helpers: clone into ~/code/<host>/<org>/<repo>, open GitHub pages
help    -- show help for a command
path    -- show $PATH, one entry per line
reload  -- re-source ~/.zshrc (picks up changes to kb)
ssh     -- manage multiple ssh-agent environments
```

### 7.2 Sub-commands and aliases

```zsh
# @cmd.git.pr.short-help: open the "new pull request" page for the current branch
# @cmd.git.pr.alias: pull
# @cmd.git.remote.short-help: git remote helpers
# @cmd.git.remote.add.short-help: `git remote add` with a normalized url
# @cmd.git.remote.add.usage: <name> <repo-url>
```

```
$ kb git <TAB>
clone compare go open pr remote     (with descriptions)    pull -- alias for pr
$ kb git remote <TAB>
add
```

### 7.3 Dynamic values

```zsh
# @cmd.ssh.set.alias: env
# @cmd.ssh.set.complete.1: run:__kb_ssh_envs
# @cmd.ssh.ls.complete: run:__kb_ssh_envs      # every positional
```

```
$ kb ssh env <TAB>
artzone  awstmp  default  gaps  personal  ...
```

### 7.4 Custom function

`kb git open` takes a fixed target, a riot.nfo key, or a file:

```zsh
# @cmd.git.open.complete.1: fn:__kb_complete_git_open
__kb_complete_git_open () {
  local -a targets keys
  local nfo
  targets=( 'wiki:the repo wiki' 'pulls:pull requests' 'pr:pull requests'
            'git:repo home page (current branch)' )
  nfo="$(__kb_git_find_nfo)"
  [[ -n $nfo ]] && keys=( ${(f)"$(jq -r '.urls | keys[]' < "$nfo" 2>/dev/null)"} )
  _describe -t targets 'github page' targets
  (( $#keys )) && _describe -t nfo-urls 'riot.nfo url' keys
  _files
}
```

### 7.5 Help everywhere

```zsh
kb () {
  _ac_wants_help kb "$@" && return 0
  ...
  case "$sub" in
    help) _ac_usage_text kb "$@" ;;
    *)    _ac_usage_text kb; return 1 ;;
  esac
}
```

`kb --help`, `kb help git`, `kb git clone --help` and `kb ssh -h` all print
generated help.  Sub-dispatchers print `_ac_usage_text kb git` for an unknown
or missing sub-command.


## 8. Implementation notes

### 8.1 Library layout

`users/kburton/zsh/lib/annotated-completion.zsh` defines:

- registration: `_ac_register`, `_ac_compdef`, `_ac_forget`
- metadata build: `_ac_ensure`, `_ac_build`, `_ac_add`, `_ac_declare`,
  `_ac_subs_add`, `_ac_opt_add`
- lookups: `_ac_sub`, `_ac_spec_for`, `_ac_walk`
- the resolver: `_ac_dispatch`
- providers: `_ac_apply_spec`, `_ac_words`, `_ac_run`, `_ac_delegate`,
  `_ac_offer_subs`, `_ac_offer_options`, `_ac_complete_help`
- help: `_ac_usage_text`, `_ac_wants_help`

### 8.2 Metadata tables and keys

Tables are global associative arrays keyed `<command>#<path>`, with an optional
`#<N>` (positional; `0` = the `complete` default) or `#<flag>`:

```zsh
typeset -gA _ac_prefix _ac_sources _ac_stamp              # per command
typeset -gA _ac_subs _ac_alias _ac_aliases _ac_help _ac_usage _ac_longhelp \
            _ac_spec _ac_opts _ac_optspec _ac_completer   # per path
```

The parse reads each source with `$(<file)` and zsh pattern matching.  There is
no `grep`/`sed` and no per-`<TAB>` subprocess.

`_ac_forget` removes a command's entries by rebuilding each table without that
command's keys (`set -A`), instead of `unset "tbl[key]"`.  This avoids the
subscript-quoting traps of keys that contain `#`.

### 8.3 Staleness

`_ac_ensure` records the sources' mtimes (`zstat`, from `zsh/stat`) at build
time.  It rebuilds when any of them change, so editing `kb.zsh` updates
completion and help at the next `<TAB>` without a reload.  `kb reload`
re-sources the file, which re-registers and also forces a rebuild.

### 8.4 Registration and `compinit`

`~/.zshrc` loads oh-my-zsh, which runs `compinit`, **before** the loop that
sources every file in `~/.zsh.d/`.  So `compdef` already exists when `kb`
registers.  `_ac_compdef` still runs `compinit` itself if `compdef` is missing,
so the library works in a shell without oh-my-zsh.

Do not run `compinit` again *after* registering.  It rebuilds `_comps` and
would drop the `compdef _ac_dispatch kb` binding.

### 8.5 Performance

- Resolution is associative-array lookups over the words on the line, which is
  negligible.
- `run:`, `fn:` and `delegate:` cost whatever they run.  Keep them local.  A
  future `@cmd.<path>.cache: <seconds>` could memoize a spec's output if needed.

### 8.6 Testing

Two harnesses are useful:

- **Stubbed**: Source the library and a script, redefine `_describe`,
  `compadd`, `_files`, `_default`, `_normal` and `compset` as functions that
  print their arguments, then set `words` / `CURRENT` / `PREFIX` / `service`
  and call `_ac_dispatch`.  This checks the resolver deterministically.
- **Real**: Drive `zsh -f -i` through `zmodload zsh/zpty`.  Run
  `compinit -u -D`, source the script, write `kb git <Tab>` and read the
  listing back.

### 8.7 Trust model

Annotations are code.  A `run:` spec is `eval`ed (in a subshell) and a `fn:`
or `completer:` names a function that is called at `<TAB>` time.  Both run with
the same trust as the file they come from.  `_ac_register` reads only the files
its caller names, and those are scripts the shell already sources, so an
annotation grants nothing that a plain line of code in the same file could not.
Only register files you would source.
