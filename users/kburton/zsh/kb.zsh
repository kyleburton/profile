# kb -- personal shell helpers.  Sourced by ~/.zshrc via ~/.zsh.d/kb (a symlink
# to this file).  Help and tab completion are both generated from the @cmd.
# annotations below; see docs/zsh-script-completion-framework.md.

typeset -g KB_SRC=${${(%):-%x}:A}
source ${KB_SRC:h}/lib/annotated-completion.zsh

# @cmd.long-help: Personal shell helpers.  `kb help <command>...` or `--help` anywhere for details.

function __kb_debug () {
  [[ -n ${DEBUG:-} ]] && print -ru2 -- "[DEBUG] $*"
  return 0
}

# ============================================================== misc

# @cmd.agent.short-help: run claude (local agent) in the current directory
# @cmd.agent.complete: none
function __kb_cmd_agent () {
  claude
}

# @cmd.reload.short-help: re-source ~/.zshrc (picks up changes to kb)
# @cmd.reload.complete: none
function __kb_cmd_reload () {
  source $HOME/.zshrc
}

# @cmd.edit.short-help: edit kb in $EDITOR, then reload
# @cmd.edit.complete: none
function __kb_cmd_edit () {
  ${EDITOR:-vim} $KB_SRC && __kb_cmd_reload
}

# @cmd.path.short-help: show $PATH, one entry per line
# @cmd.path.complete: none
function __kb_cmd_path () {
  print -rl -- $path
}

# @cmd.help.short-help: show help for a command
# @cmd.help.usage: [<command>...]
# @cmd.help.complete: fn:_ac_complete_help

# ============================================================== git (was: rclone)

# @cmd.git.short-help: git helpers: clone into ~/code/<host>/<org>/<repo>, open GitHub pages
# @cmd.git.long-help: Repos live under ~/code/<host>/<org>/<repo>; `open`, `pr` and `compare`
# @cmd.git.long-help: work out the GitHub URL from the current directory or the origin remote.

function __kb_git_looks_like_golang_import () {
  [[ $1 =~ '.+\..+/.+' ]]
}

function __kb_git_looks_like_git_url () {
  [[ $1 =~ 'git@.*' ]]
}

function __kb_git_looks_like_http_url () {
  [[ $1 =~ 'https?://.*' ]]
}

function __kb_git_url_host () {
  local url="$1"
  __kb_debug "$0: url=$url"
  if __kb_git_looks_like_git_url "$url"; then
    echo "$url" | cut -f1 -d: | cut -f2 -d@
    return 0
  fi
  if __kb_git_looks_like_http_url "$url"; then
    echo "$url" | cut -f3 -d/
    return 0
  fi
  if __kb_git_looks_like_golang_import "$url"; then
    echo "$url" | cut -f1 -d/
    return 0
  fi
  return 1
}

function __kb_git_url_path () {
  local url="$1" lpath
  __kb_debug "$0: url=$url"
  if __kb_git_looks_like_git_url "$url"; then
    lpath="$(echo "$url" | cut -f2 -d:)"
    echo "${lpath%.git}"
    return 0
  fi
  if __kb_git_looks_like_http_url "$url"; then
    lpath="$(echo "$url" | cut -f4-5 -d/)"
    echo "${lpath%.git}"
    return 0
  fi
  if __kb_git_looks_like_golang_import "$url"; then
    echo "$url" | cut -f2-3 -d/
    return 0
  fi
  return 1
}

# Turn any url-ish thing into something `git clone` accepts (prefers ssh urls).
function __kb_git_normalize_url () {
  local repo_url="$1"
  __kb_debug "$0: repo_url=$repo_url"

  if __kb_git_looks_like_git_url "$repo_url"; then
    echo "$repo_url"
    return 0
  fi

  if __kb_git_looks_like_http_url "$repo_url"; then
    local host_and_auth pathing
    host_and_auth="$(echo "$repo_url" | cut -f3 -d/)"
    pathing="$(echo "$repo_url" | cut -f4-5 -d/)"
    if [[ $pathing =~ '.+\.git' ]]; then
      echo "$repo_url"
      return 0
    fi
    echo "git@$host_and_auth:$pathing.git"
    return 0
  fi

  if __kb_git_looks_like_golang_import "$repo_url"; then
    echo "git@$(__kb_git_url_host "$repo_url"):$(__kb_git_url_path "$repo_url").git"
    return 0
  fi

  return 1
}

# <host>/<org>/<repo> for the current directory (under ~/code or $GOPATH/src).
function __kb_git_gh_url () {
  if [[ "$PWD" = $HOME/code/* ]]; then
    echo "${PWD#$HOME/code/}" | cut -f1-3 -d/
    return 0
  fi
  if [[ -n "${GOPATH:-}" && "$PWD" = $GOPATH/src/* ]]; then
    echo "${PWD#$GOPATH/src/}" | cut -f1-3 -d/
    return 0
  fi
  echo "Unable to determine GH URL from PWD=$PWD" >&2
  return 1
}

# Clone <url> into <basedir>/<host>/<org>/<repo> (or cd there if it exists).
function __kb_git_clone_into () {
  local basedir="$1" repo_url="$2"
  local repo_host repo_path local_parent_dir local_dname

  repo_host="$(__kb_git_url_host "$repo_url")"
  if [[ -z "$repo_host" ]]; then
    echo "Error: arg doesn't look like a git url? $repo_url"
    return 1
  fi
  repo_path="$(__kb_git_url_path "$repo_url")"
  local_parent_dir="$basedir/$repo_host/$(dirname "$repo_path")"
  local_dname="$(basename "$repo_path")"

  __kb_debug "$0: repo_url=$repo_url repo_host=$repo_host repo_path=$repo_path local_parent_dir=$local_parent_dir"

  test -d "$local_parent_dir" || mkdir -p "$local_parent_dir" || :
  cd "$local_parent_dir" || return 1
  if [[ -d "$local_dname" ]]; then
    cd "$local_dname" || return 1
    echo "Looks like you already have $repo_url, perhaps you'd like to:"
    echo ""
    echo "git pull origin master"
    echo ""
  else
    __kb_debug "$0: git clone $(__kb_git_normalize_url "$repo_url")"
    git clone "$(__kb_git_normalize_url "$repo_url")" || return 1
    cd "$local_dname" || return 1
  fi
}

# @cmd.git.clone.short-help: clone a repo into ~/code/<host>/<org>/<repo> and cd into it
# @cmd.git.clone.usage: <repo-url>
# @cmd.git.clone.long-help: Use in place of `git clone`; accepts any of:
# @cmd.git.clone.long-help:   git ssh urls:                  git@git.host:org/repo.git
# @cmd.git.clone.long-help:   http(s) urls:                  https://git.host/org/repo.git
# @cmd.git.clone.long-help:   golang import paths:           git.host/org/repo/package
# @cmd.git.clone.long-help:   (almost) any github site url:  https://github.com/org/repo/pull/134
# @cmd.git.clone.complete.1: none
function __kb_cmd_git_clone () {
  if [[ -z "${1:-}" ]]; then
    _ac_usage_text kb git clone
    return 1
  fi
  __kb_git_clone_into "$HOME/code" "$1" || return 1
  if [[ -e main.go ]]; then
    echo "It looks like this is a go project (./main.go), perhaps you'd like to:"
    echo ""
    echo "  kb git go $1"
    echo ""
  fi
}

# @cmd.git.go.short-help: clone a go repo into $GOPATH/src/<host>/<org>/<repo> and cd into it
# @cmd.git.go.usage: <repo-url>
# @cmd.git.go.complete.1: none
function __kb_cmd_git_go () {
  if [[ -z "${1:-}" ]]; then
    echo "Error: you need to supply a url-like thing"
    return 1
  fi
  if [[ -z "${GOPATH:-}" ]]; then
    echo "Error: there is no GOPATH set, I'm not sure where you'd want me to clone $1 ..."
    return 1
  fi
  __kb_git_clone_into "$GOPATH/src" "$(__kb_git_normalize_url "$1")"
}

# Walk up from $PWD to the directory holding riot.nfo; print it.
function __kb_git_find_nfo () {
  local dir=$PWD
  while [[ $dir != / ]]; do
    if [[ -e $dir/riot.nfo ]]; then
      print -r -- $dir/riot.nfo
      return 0
    fi
    [[ -d $dir/.git ]] && return 1
    dir=${dir:h}
  done
  return 1
}

function __kb_git_open_nfo_url () {
  local nfo url
  nfo="$(__kb_git_find_nfo)"
  if [[ -z "$1" ]]; then
    _ac_usage_text kb git open
    if [[ -n $nfo ]]; then
      echo ""
      echo "  riot.nfo urls:"
      for url in $(jq -r '.urls | keys[]' < "$nfo"); do
        echo "    kb git open $url"
      done
    fi
    return 1
  fi

  if [[ -z $nfo ]]; then
    echo "Error: this project doesn't seem to have a riot.nfo file"
    return 1
  fi

  url="$(jq -r ".urls[\"$1\"]" < "$nfo")"
  if [[ -z "$url" || "$url" == null ]]; then
    echo "Error: no url found for $1 in $nfo:"
    for url in $(jq -r '.urls | keys[]' < "$nfo"); do
      echo "  kb git open $url"
    done
    return 1
  fi
  open "$url"
}

# @cmd.git.open.short-help: open the GitHub page for the current repo, a file in it, or a riot.nfo url
# @cmd.git.open.usage: (wiki|pulls|git|<file>|<nfo-key>)
# @cmd.git.open.long-help:   wiki              the repo's wiki
# @cmd.git.open.long-help:   pr | pulls        the repo's pull requests
# @cmd.git.open.long-help:   . | g | gh | git  the repo home page (current branch)
# @cmd.git.open.long-help:   <file>            the file's page on the current branch
# @cmd.git.open.long-help:   <nfo-key>         a url from the nearest riot.nfo
# @cmd.git.open.complete.1: fn:__kb_complete_git_open
function __kb_cmd_git_open () {
  local cmd="${1:-}" gh_url branch rel_path
  gh_url="$(__kb_git_gh_url)" || return 1
  branch="$(git rev-parse --abbrev-ref HEAD)"

  if [[ -n "$cmd" && -e "$cmd" ]]; then
    # --show-prefix is "" at the repo root, else "sub/dir/" (trailing slash)
    rel_path="$(git rev-parse --show-prefix)${cmd#./}"
    if [[ -d "$cmd" ]]; then
      open "https://$gh_url/tree/$branch/$rel_path"
    else
      open "https://$gh_url/blob/$branch/$rel_path"
    fi
    return 0
  fi

  case "$cmd" in
    wiki)
      open "https://$gh_url/wiki" ;;
    pr|pulls)
      open "https://$gh_url/pulls" ;;
    .|g|git|gh)
      if [[ "$branch" == (master|main) ]]; then
        open "https://$gh_url"
      else
        open "https://$gh_url/tree/$branch"
      fi ;;
    *)
      __kb_git_open_nfo_url "$@" ;;
  esac
}

function __kb_complete_git_open () {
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

# @cmd.git.pr.short-help: open the "new pull request" page for the current branch
# @cmd.git.pr.alias: pull
# @cmd.git.pr.complete: none
function __kb_cmd_git_pr () {
  local gh_url branch
  gh_url="$(__kb_git_gh_url)" || return 1
  branch="$(git rev-parse --abbrev-ref HEAD)"
  open "https://$gh_url/pull/new/$branch"
}

# @cmd.git.compare.short-help: open the compare view for the current branch (uses remote.origin.url)
# @cmd.git.compare.complete: none
function __kb_cmd_git_compare () {
  local branchname git_url gh_url host org_and_repo
  branchname="$(git rev-parse --abbrev-ref HEAD)"
  git_url="$(git config --get remote.origin.url)"
  if [[ -z "$git_url" ]]; then
    echo "Error: unable to get remote.origin.url"
    return 1
  fi
  host="$(__kb_git_url_host "$git_url")"
  org_and_repo="$(__kb_git_url_path "$git_url")"
  if [[ -z "$host" || -z "$org_and_repo" ]]; then
    echo "Error: can't parse remote.origin.url: $git_url" >&2
    return 1
  fi
  gh_url="https://$host/$org_and_repo/compare/$branchname?expand=1"
  echo "open: $git_url => $gh_url"
  open "$gh_url"
}

# @cmd.git.remote.short-help: git remote helpers
# @cmd.git.remote.add.short-help: `git remote add` with a normalized url
# @cmd.git.remote.add.usage: <name> <repo-url>
# @cmd.git.remote.add.complete: none
function __kb_cmd_git_remote_add () {
  if [[ $# -ne 2 ]]; then
    _ac_usage_text kb git remote add
    return 1
  fi
  local remote_name="$1" git_url
  git_url="$(__kb_git_normalize_url "$2")" || return 1
  git remote add "$remote_name" "$git_url"
}

function __kb_cmd_git_remote () {
  local sub="${1:-}"
  (( $# )) && shift
  case "$sub" in
    add)  __kb_cmd_git_remote_add "$@" ;;
    *)
      [[ -n $sub ]] && echo "kb git remote: unknown command: $sub" >&2
      _ac_usage_text kb git remote
      return 1 ;;
  esac
}

function __kb_cmd_git () {
  local sub="${1:-}"
  (( $# )) && shift
  case "$sub" in
    clone)     __kb_cmd_git_clone "$@" ;;
    go)        __kb_cmd_git_go "$@" ;;
    open)      __kb_cmd_git_open "$@" ;;
    pr|pull)   __kb_cmd_git_pr "$@" ;;
    compare)   __kb_cmd_git_compare "$@" ;;
    remote)    __kb_cmd_git_remote "$@" ;;
    *)
      [[ -n $sub ]] && echo "kb git: unknown command: $sub" >&2
      _ac_usage_text kb git
      return 1 ;;
  esac
}

# ============================================================== ssh (was: rssh)

# @cmd.ssh.short-help: manage multiple ssh-agent environments
# @cmd.ssh.long-help: Each environment is a directory ~/.ssh/environments/<env> holding key files
# @cmd.ssh.long-help: (*.pem, *.pub) and the agent.env of the ssh-agent serving it.  The current
# @cmd.ssh.long-help: environment is $RSSH_ENV.

typeset -g KB_SSH_ENVDIR="$HOME/.ssh/environments"

if [[ -e "$KB_SSH_ENVDIR/default/agent.env" ]]; then
  source "$KB_SSH_ENVDIR/default/agent.env" >/dev/null 2>&1
fi

function __kb_ssh_init () {
  if [[ ! -d "$KB_SSH_ENVDIR" ]]; then
    mkdir -p "$KB_SSH_ENVDIR"
    chmod 700 "$KB_SSH_ENVDIR"
  fi
}

function __kb_ssh_envfile () {
  echo "$KB_SSH_ENVDIR/$1/agent.env"
}

function __kb_ssh_envs () {
  print -rl -- $KB_SSH_ENVDIR/*(N/:t)
}

function __kb_ssh_keyfiles () {
  print -rl -- $KB_SSH_ENVDIR/$1/*.(pem|pub)(N)
}

function __kb_ssh_agent_is_running () {
  ssh-add -l >/dev/null 2>&1
  [[ $? -ne 2 ]]
}

# True if the agent recorded in <env>'s agent.env is alive.  Runs in a
# subshell so the current shell's SSH_* vars are untouched.
function __kb_ssh_env_is_running () {
  local envfile
  envfile="$(__kb_ssh_envfile "$1")"
  [[ -r $envfile ]] || return 1
  ( source "$envfile" >/dev/null; __kb_ssh_agent_is_running )
}

function __kb_ssh_stop_env () {
  local envfile pid
  envfile="$(__kb_ssh_envfile "$1")"
  [[ -r $envfile ]] || return 0
  pid="$(source "$envfile" >/dev/null; print -r -- "$SSH_AGENT_PID")"
  if [[ -n "$pid" ]]; then
    echo "Stopping agent: $1 : $pid"
    kill "$pid" 2>/dev/null
  fi
}

function __kb_ssh_start_env () {
  local envname="$1" envfile key keyfile
  envfile="$(__kb_ssh_envfile "$envname")"
  [[ -d ${envfile:h} ]] || mkdir -p "${envfile:h}"

  if __kb_ssh_env_is_running "$envname"; then
    echo "$envname: agent already running; using it (kb ssh reinit $envname to restart)"
    source "$envfile" >/dev/null
    return 0
  fi

  ssh-agent > "$envfile"
  source "$envfile" >/dev/null

  for key in $(__kb_ssh_keyfiles "$envname"); do
    keyfile="${key%.pub}"
    if [[ -e "$keyfile" ]]; then
      echo "add key: $keyfile"
      ssh-add "$keyfile"
    fi
  done
}

# @cmd.ssh.set.short-help: switch this shell to an environment's agent (offers to create it)
# @cmd.ssh.set.usage: <env>
# @cmd.ssh.set.alias: env
# @cmd.ssh.set.complete.1: run:__kb_ssh_envs
function __kb_cmd_ssh_set () {
  local envname="${1:-}" envfile answer
  echo "The current ssh environment is: ${RSSH_ENV:-none}"
  if [[ -z "$envname" ]]; then
    for envname in $(__kb_ssh_envs); do
      echo "  kb ssh set $envname"
    done
    return 1
  fi

  envfile="$(__kb_ssh_envfile "$envname")"
  echo "Switching from ${RSSH_ENV:-none} to $envname"
  export RSSH_ENV="$envname"
  if [[ ! -e "$envfile" ]]; then
    echo "No such environment: $envname / $envfile"
    echo -n "Would you like to create one? (y/n): "
    read answer
    [[ "$answer" == y ]] && __kb_ssh_start_env "$envname"
    return 0
  fi

  source "$envfile"
  if ! __kb_ssh_agent_is_running; then
    echo "$envname is not running, starting it"
    __kb_ssh_start_env "$envname"
  fi
}

# @cmd.ssh.ls.short-help: list the key files in each environment
# @cmd.ssh.ls.usage: [<env>...]
# @cmd.ssh.ls.complete: run:__kb_ssh_envs
function __kb_cmd_ssh_ls () {
  local envname f
  local -a envnames
  envnames=( "$@" )
  (( $#envnames )) || envnames=( $(__kb_ssh_envs) )
  for envname in $envnames; do
    for f in $(__kb_ssh_keyfiles "$envname"); do
      echo "$envname: $f"
    done
  done
}

# @cmd.ssh.init.short-help: start a new agent for an environment and load its keys (default: $RSSH_ENV)
# @cmd.ssh.init.usage: [<env>]
# @cmd.ssh.init.complete.1: run:__kb_ssh_envs
function __kb_cmd_ssh_init () {
  __kb_ssh_start_env "${1:-$RSSH_ENV}"
}

# @cmd.ssh.reinit.short-help: kill and restart an environment's agent (default: $RSSH_ENV)
# @cmd.ssh.reinit.usage: [<env>]
# @cmd.ssh.reinit.complete.1: run:__kb_ssh_envs
function __kb_cmd_ssh_reinit () {
  __kb_ssh_stop_env "${1:-$RSSH_ENV}"
  __kb_ssh_start_env "${1:-$RSSH_ENV}"
}

function __kb_cmd_ssh () {
  local sub="${1:-}"
  (( $# )) && shift
  __kb_ssh_init
  case "$sub" in
    set|env)  __kb_cmd_ssh_set "$@" ;;
    ls)       __kb_cmd_ssh_ls "$@" ;;
    init)     __kb_cmd_ssh_init "$@" ;;
    reinit)   __kb_cmd_ssh_reinit "$@" ;;
    *)
      [[ -n $sub ]] && echo "kb ssh: unknown command: $sub" >&2
      _ac_usage_text kb ssh
      return 1 ;;
  esac
}

# ============================================================== dev-init

typeset -g KB_DEV_ROOT="$HOME/code/snapclean.me"

# Print the directory under $KB_DEV_ROOT that <arg> names: a path (absolute or
# relative to $PWD), or relative to $KB_DEV_ROOT or its parent.
function __kb_dev_find_dir () {
  local dir
  for dir in "${1:a}" "$KB_DEV_ROOT/$1" "${KB_DEV_ROOT:h}/$1"; do
    dir="${dir:a}"
    if [[ -d "$dir" && "$dir" == "$KB_DEV_ROOT"/* ]]; then
      print -r -- "$dir"
      return 0
    fi
  done
  return 1
}

# True if <arg> is evidently a path rather than a repo url.  Needed because
# "artzonewestla.com/typo" also looks like a golang import path.
function __kb_dev_looks_like_path () {
  [[ "$1" == (/|./|../)* || "$1" == "${KB_DEV_ROOT:t}"(|/*) || -d "$KB_DEV_ROOT/${1%%/*}" ]]
}

# Create ./.tmux.conf from the template, unless there already is one.
function __kb_dev_init_tmux_conf () {
  [[ -e .tmux.conf || -L .tmux.conf ]] && return 0
  local template="${KB_SRC:h}/templates/dev-init.tmux.conf" name="${${PWD:t}//./-}" conf
  # must agree with the name named-tmux computes
  if [[ -e .named-tmux ]]; then
    name="$(grep '^NAME=' .named-tmux | cut -f2 -d=)"
  fi
  conf="$(<"$template")" || return 1
  print -r -- "${conf//__SESSION_NAME__/${(q)name}}" > .tmux.conf || return 1
  echo "Created $PWD/.tmux.conf"
}

# @cmd.dev-init.short-help: set up .tmux.conf for a project and launch / re-connect to its tmux session
# @cmd.dev-init.usage: [<repo-url>|<dir>]
# @cmd.dev-init.long-help: Creates ./.tmux.conf if there isn't one, then runs `named-tmux`.
# @cmd.dev-init.long-help:   (no argument)  use the current directory
# @cmd.dev-init.long-help:   <dir>          cd to a directory under ~/code/snapclean.me first,
# @cmd.dev-init.long-help:                  e.g. rigging-tools or snapclean.me/rigging-tools
# @cmd.dev-init.long-help:   <repo-url>     `kb git clone <repo-url>` first (cd if already cloned)
# @cmd.dev-init.complete.1: fn:__kb_complete_dev_init
# @cmd.dev-init.complete: none
function __kb_cmd_dev_init () {
  local dir
  if (( $# > 1 )); then
    _ac_usage_text kb dev-init
    return 1
  fi
  if [[ -n "${1:-}" ]]; then
    if dir="$(__kb_dev_find_dir "$1")"; then
      cd "$dir" || return 1
    elif __kb_dev_looks_like_path "$1"; then
      echo "Error: no such directory under $KB_DEV_ROOT: $1" >&2
      return 1
    else
      __kb_cmd_git_clone "$1" || return 1
    fi
  fi
  __kb_dev_init_tmux_conf || return 1
  named-tmux
}

function __kb_complete_dev_init () {
  _files -/ -W "$KB_DEV_ROOT"
}

# ============================================================== dispatcher

function kb () {
  _ac_wants_help kb "$@" && return 0
  local sub="${1:-}"
  (( $# )) && shift
  case "$sub" in
    agent)   __kb_cmd_agent ;;
    reload)  __kb_cmd_reload ;;
    edit)    __kb_cmd_edit ;;
    path)    __kb_cmd_path ;;
    git)     __kb_cmd_git "$@" ;;
    ssh)     __kb_cmd_ssh "$@" ;;
    dev-init) __kb_cmd_dev_init "$@" ;;
    help)    _ac_usage_text kb "$@" ;;
    *)
      [[ -n $sub ]] && echo "kb: unknown command: $sub" >&2
      _ac_usage_text kb
      return 1 ;;
  esac
}

_ac_register kb --prefix '@cmd.' "$KB_SRC"
_ac_compdef kb
