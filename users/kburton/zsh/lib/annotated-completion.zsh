# annotated-completion.zsh -- annotation-driven tab completion (and help) for
# zsh dispatcher functions.  Command-agnostic; see
# docs/zsh-script-completion-framework.md for the design and grammar.
#
#   source .../lib/annotated-completion.zsh
#   _ac_register mycmd [--prefix '@cmd.'] <source-file>...
#   _ac_compdef  mycmd
#
# All tables are keyed "<command>#<path>[#<index-or-flag>]"; the root path is "".

zmodload -F zsh/stat b:zstat 2>/dev/null

typeset -gA _ac_prefix _ac_sources _ac_stamp
typeset -gA _ac_subs _ac_alias _ac_aliases _ac_help _ac_usage _ac_longhelp \
            _ac_spec _ac_opts _ac_optspec _ac_completer
typeset -ga _ac_tables
_ac_tables=( _ac_subs _ac_alias _ac_aliases _ac_help _ac_usage _ac_longhelp
             _ac_spec _ac_opts _ac_optspec _ac_completer )

# ---------------------------------------------------------------- registration

# _ac_register <command> [--prefix <prefix>] <source>...
_ac_register () {
  emulate -L zsh
  local cmd=$1 prefix='@cmd.'
  shift
  if [[ $1 == --prefix ]]; then
    prefix=$2
    shift 2
  fi
  _ac_forget $cmd
  _ac_prefix[$cmd]=$prefix
  _ac_sources[$cmd]=${(F)${@:A}}
  unset "_ac_stamp[$cmd]"
}

# _ac_compdef <command>... : make sure compinit has run, then bind the resolver.
_ac_compdef () {
  emulate -L zsh
  if (( ! $+functions[compdef] )); then
    autoload -Uz compinit && compinit
  fi
  local cmd
  for cmd; do
    compdef _ac_dispatch $cmd
  done
}

# _ac_forget <command> : drop every metadata entry for <command>.
_ac_forget () {
  emulate -L zsh
  local cmd=$1 t
  local -a kv out
  integer i
  for t in $_ac_tables; do
    kv=( "${(@Pkv)t}" )
    out=()
    for (( i = 1; i < $#kv; i += 2 )); do
      [[ ${kv[i]} == "$cmd#"* ]] || out+=( "${kv[i]}" "${kv[i+1]}" )
    done
    set -A $t "${out[@]}"
  done
}

# ---------------------------------------------------------------- metadata build

# _ac_ensure <command> : (re)build the tables if never built or a source changed.
_ac_ensure () {
  emulate -L zsh
  local cmd=$1 src stamp=""
  local -a m
  for src in ${(f)_ac_sources[$cmd]}; do
    m=()
    zstat -A m +mtime -- $src 2>/dev/null
    stamp+="${m[1]:-0},"
  done
  [[ ${_ac_stamp[$cmd]-} == $stamp ]] && return 0
  _ac_build $cmd
  _ac_stamp[$cmd]=$stamp
}

_ac_build () {
  emulate -L zsh
  setopt extendedglob
  local cmd=$1 prefix=${_ac_prefix[$cmd]} src line key val
  _ac_forget $cmd
  for src in ${(f)_ac_sources[$cmd]}; do
    [[ -r $src ]] || continue
    for line in "${(@f)$(<$src)}"; do
      # "# @<prefix><key>: <value>" -- exactly one space after ':' is dropped,
      # so long-help indentation survives.
      [[ $line == (#b)[[:space:]]#\#[[:space:]]#${(b)prefix}([^:[:space:]]#):( |)(*) ]] || continue
      key=$match[1]
      val=${match[3]%%[[:space:]]#}
      # Split the key suffix off the end; the rest is the command path.
      [[ $key == (#b)(|*.)(subcommands|complete|complete.<1->|options|option.-*|completer|alias|usage|short-help|long-help) ]] || continue
      _ac_add $cmd "${match[1]%.}" "$match[2]" "$val"
    done
  done
}

# _ac_add <command> <path> <kind> <value>
_ac_add () {
  emulate -L zsh
  local cmd=$1 cpath=$2 kind=$3 val=$4
  local k="$cmd#$cpath" w parent last
  _ac_declare $cmd "$cpath"
  case $kind in
    (subcommands)
      for w in ${(z)val}; do _ac_subs_add $cmd "$cpath" $w; done ;;
    (alias)
      [[ -z $cpath ]] && return
      parent=${cpath%.*}; [[ $parent == $cpath ]] && parent=""
      last=${cpath##*.}
      for w in ${(z)val}; do
        _ac_alias[$cmd#$parent#$w]=$last
        _ac_aliases[$cmd#$parent]+=" $w"
      done ;;
    (short-help) _ac_help[$k]=${_ac_help[$k]:+${_ac_help[$k]} }$val ;;
    (usage)      _ac_usage[$k]=${_ac_usage[$k]:+${_ac_usage[$k]} }$val ;;
    (long-help)
      if (( ${+_ac_longhelp[$k]} )); then
        _ac_longhelp[$k]+=$'\n'$val
      else
        _ac_longhelp[$k]=$val
      fi ;;
    (complete)   _ac_spec[$k#0]=${_ac_spec[$k#0]:+${_ac_spec[$k#0]} }$val ;;
    (complete.*)
      w=${kind#complete.}
      _ac_spec[$k#$w]=${_ac_spec[$k#$w]:+${_ac_spec[$k#$w]} }$val ;;
    (options)
      for w in ${(z)val}; do _ac_opt_add $k $w; done ;;
    (option.*)
      w=${kind#option.}
      _ac_opt_add $k $w
      _ac_optspec[$k#$w]=${_ac_optspec[$k#$w]:+${_ac_optspec[$k#$w]} }$val ;;
    (completer)  _ac_completer[$k]=$val ;;
  esac
}

# Any annotation at a.b.c declares a under the root, b under a, c under a.b.
_ac_declare () {
  local cmd=$1 cpath=$2 parent="" seg
  [[ -z $cpath ]] && return
  for seg in ${(s:.:)cpath}; do
    _ac_subs_add $cmd "$parent" $seg
    parent=${parent:+$parent.}$seg
  done
}

_ac_subs_add () {
  local k="$1#$2"
  (( ${${(z)_ac_subs[$k]}[(Ie)$3]} )) || _ac_subs[$k]+=" $3"
}

_ac_opt_add () {
  (( ${${(z)_ac_opts[$1]}[(Ie)$2]} )) || _ac_opts[$1]+=" $2"
}

# ---------------------------------------------------------------- lookups

# _ac_sub <command> <path> <word> : REPLY=canonical sub-command name, or fail.
_ac_sub () {
  local k="$1#$2"
  if (( ${${(z)_ac_subs[$k]}[(Ie)$3]} )); then
    REPLY=$3
    return 0
  fi
  if [[ -n ${_ac_alias[$k#$3]} ]]; then
    REPLY=${_ac_alias[$k#$3]}
    return 0
  fi
  return 1
}

# _ac_spec_for <command>#<path> <N> : REPLY=complete.<N>, else complete.
_ac_spec_for () {
  REPLY=${_ac_spec[$1#$2]:-${_ac_spec[$1#0]}}
  [[ -n $REPLY ]]
}

# _ac_walk <command> <word>... : REPLY=deepest path the words name (flags skipped).
_ac_walk () {
  local cmd=$1 cpath="" w
  shift
  for w; do
    [[ $w == -* ]] && continue
    _ac_sub $cmd "$cpath" "$w" || break
    cpath=${cpath:+$cpath.}$REPLY
  done
  REPLY=$cpath
}

# ---------------------------------------------------------------- the resolver

_ac_dispatch () {
  emulate -L zsh
  setopt extendedglob

  local _ac_cmd=$service
  (( ${+_ac_prefix[$_ac_cmd]} )) || _ac_cmd=${words[1]:t}
  (( ${+_ac_prefix[$_ac_cmd]} )) || return 1
  _ac_ensure $_ac_cmd

  # Walk the words before the cursor: descend through sub-commands, skip flags
  # (and the value of a flag that has a value spec), count positionals.
  local _ac_path="" w flag pending="" REPLY
  integer i=2 pos=0 noopts=0 _ac_argstart=2
  while (( i < CURRENT )); do
    w=${words[i]}
    if (( ! noopts )) && [[ $w == -?* ]]; then
      if [[ $w == -- ]]; then
        noopts=1
      elif [[ $w != *=* && -n ${_ac_optspec[$_ac_cmd#$_ac_path#$w]} ]]; then
        (( i + 1 == CURRENT )) && pending=$w
        (( i += 2 ))
        continue
      fi
    elif (( pos == 0 )) && _ac_sub $_ac_cmd "$_ac_path" "$w"; then
      _ac_path=${_ac_path:+$_ac_path.}$REPLY
      _ac_argstart=i+1
    else
      (( pos++ ))
    fi
    (( i++ ))
  done

  # Visible to completer/fn: functions (zsh locals are dynamically scoped).
  integer _ac_pos=pos+1
  local k="$_ac_cmd#$_ac_path"

  if [[ -n ${_ac_completer[$k]} ]]; then
    ${_ac_completer[$k]}
    return
  fi

  # A delegated path hands everything past its own sub-commands to the tool,
  # flags included.
  if [[ ${_ac_spec[$k#0]} == [[:space:]]#delegate:* ]] && { (( pos > 0 )) || [[ $PREFIX == -* ]] }; then
    _ac_apply_spec "${_ac_spec[$k#0]}"
    return
  fi

  if [[ -n $pending ]]; then
    _ac_apply_spec "${_ac_optspec[$k#$pending]}"
    return
  fi

  if (( ! noopts )) && [[ $PREFIX == -* ]]; then
    if [[ $PREFIX == *=* ]]; then
      flag=${PREFIX%%=*}
      compset -P '*='
      _ac_apply_spec "${_ac_optspec[$k#$flag]:-none}"
    else
      _ac_offer_options $k
    fi
    return
  fi

  if (( pos == 0 )) && [[ -n ${_ac_subs[$k]} ]]; then
    local ret=1
    _ac_offer_subs $_ac_cmd "$_ac_path" && ret=0
    if _ac_spec_for $k 1; then
      _ac_apply_spec "$REPLY" && ret=0
    fi
    return ret
  fi

  if _ac_spec_for $k $_ac_pos; then
    _ac_apply_spec "$REPLY"
  else
    _default
  fi
}

# ---------------------------------------------------------------- providers

_ac_apply_spec () {
  local spec=${1##[[:space:]]#}
  case $spec in
    (none)         return 0 ;;
    (files)        _files ;;
    (files:*)      _files -g "${spec#files:}" ;;
    (dirs)         _files -/ ;;
    (words:*)      _ac_words "${spec#words:}" ;;
    (run:*)        _ac_run "${spec#run:}" ;;
    (fn:*)         ${${spec#fn:}//[[:space:]]/} ;;
    (delegate:*)   _ac_delegate ${${spec#delegate:}//[[:space:]]/} ;;
    (*)            _ac_words "$spec" ;;
  esac
}

# Whitespace-separated, zsh-quoted items; "value:description" (escape a ':' in
# the value as '\:', inside quotes).
_ac_words () {
  local -a items
  items=( ${(Q)${(z)1}} )
  (( $#items )) && _describe -t values 'value' items
}

# One candidate per output line; "value<TAB>description" adds a description.
_ac_run () {
  local out line
  local -a items
  out=$(eval "$1" 2>/dev/null)
  for line in ${(f)out}; do
    if [[ $line == *$'\t'* ]]; then
      items+=( "${${line%%$'\t'*}//:/\\:}:${line#*$'\t'}" )
    else
      items+=( "${line//:/\\:}" )
    fi
  done
  (( $#items )) && _describe -t values 'value' items
}

# Complete as if the words after the current path were typed after <tool>.
_ac_delegate () {
  words=( $1 "${(@)words[_ac_argstart,-1]}" )
  (( CURRENT = CURRENT - _ac_argstart + 2 ))
  _normal
}

_ac_offer_subs () {
  local cmd=$1 cpath=$2 k="$1#$2" w full
  local -a items als
  for w in ${(z)_ac_subs[$k]}; do
    full=${cpath:+$cpath.}$w
    items+=( "${w//:/\\:}${_ac_help[$cmd#$full]:+:${_ac_help[$cmd#$full]}}" )
  done
  for w in ${(z)_ac_aliases[$k]}; do
    als+=( "${w//:/\\:}:alias for ${_ac_alias[$k#$w]}" )
  done
  local ret=1
  (( $#items )) && _describe -t commands 'command' items && ret=0
  (( $#als ))   && _describe -t aliases 'alias' als && ret=0
  return ret
}

# Flags with a value spec complete as "--flag=" (no trailing space).
_ac_offer_options () {
  local k=$1 f
  local -a plain valued expl
  for f in ${(z)_ac_opts[$k]} --help; do
    if [[ $f == --* && -n ${_ac_optspec[$k#$f]} ]]; then
      valued+=( $f )
    else
      plain+=( $f )
    fi
  done
  _description options expl 'option'
  compadd "$expl[@]" -- $plain
  (( $#valued )) && compadd "$expl[@]" -S = -- $valued
  return 0
}

# Built-in fn: for "<cmd> help <path words...>": offers the sub-commands of the
# path typed so far.
_ac_complete_help () {
  _ac_walk $_ac_cmd "${(@)words[_ac_argstart,CURRENT-1]}"
  _ac_offer_subs $_ac_cmd "$REPLY"
}

# ---------------------------------------------------------------- help text

# _ac_usage_text <command> [<word>...] : help for the deepest path the words name.
_ac_usage_text () {
  emulate -L zsh
  local cmd=$1 REPLY w full
  shift
  _ac_ensure $cmd
  _ac_walk $cmd "$@"
  local cpath=$REPLY k="$cmd#$REPLY"
  local title="$cmd${cpath:+ ${cpath//./ }}"

  print -r -- "$title${_ac_usage[$k]:+ ${_ac_usage[$k]}}${_ac_help[$k]:+  -  ${_ac_help[$k]}}"
  if [[ -n ${_ac_longhelp[$k]} ]]; then
    print
    print -r -- "${_ac_longhelp[$k]}"
  fi

  local -a lhs rhs
  for w in ${(z)_ac_subs[$k]}; do
    full=${cpath:+$cpath.}$w
    lhs+=( "$title $w${_ac_usage[$cmd#$full]:+ ${_ac_usage[$cmd#$full]}}" )
    rhs+=( "${_ac_help[$cmd#$full]}" )
  done
  for w in ${(z)_ac_aliases[$k]}; do
    lhs+=( "$title $w" )
    rhs+=( "alias for ${_ac_alias[$k#$w]}" )
  done
  if (( $#lhs )); then
    integer width=0 i
    for w in $lhs; do (( $#w > width )) && width=$#w; done
    print
    for (( i = 1; i <= $#lhs; i++ )); do
      printf '  %-*s  %s\n' $width "${lhs[i]}" "${rhs[i]}"
    done
  fi
  if [[ -n ${_ac_opts[$k]} ]]; then
    print
    print -r -- "  options: ${${_ac_opts[$k]}# }"
  fi
}

# _ac_wants_help <command> "$@" : if the args contain -h/--help (before "--"),
# print help for the path they name and succeed; dispatchers call this first.
_ac_wants_help () {
  emulate -L zsh
  local cmd=$1 w
  shift
  for w; do
    [[ $w == -- ]] && return 1
    if [[ $w == (-h|--help) ]]; then
      _ac_usage_text $cmd "$@"
      return 0
    fi
  done
  return 1
}
