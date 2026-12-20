# Memo's terminal session: runs each terminal block in this one shell, so folders and variables carry over.
# See PROTOCOL.md.
emulate zsh
setopt no_nomatch interactive_comments no_bg_nice # pip install name[extra] works without quotes
__memo_token=$MEMO_TOKEN __memo_dir=$MEMO_DIR
unset MEMO_TOKEN MEMO_DIR
integer __memo_count=0 __memo_stopped=0

__memo_frame() { printf '\x1e%s\t%s\t%s\x1e' $__memo_token $1 "$2" }
__memo_error() {
  local file=$__memo_dir/sh$((++__memo_count))
  print -r -- $1 >$file
  __memo_frame error $file
}
__memo_finish() {
  if (( __memo_stopped )); then __memo_error "Stopped."
  elif (( $1 )); then __memo_error "The last command ended with exit code $1."
  fi
  __memo_frame done "" >&2
  if (( $1 || __memo_stopped )); then __memo_frame done error; else __memo_frame done ok; fi
}

TRAPINT() { __memo_stopped=1; return 130 }
# "exit" ends the session, as it closes a Terminal window. The next block starts a new one.
zshexit() { __memo_finish $? }

# These take over a whole window, which a note doesn't have.
for __memo_name in vim vi nvim nano pico emacs top htop screen tmux; do
  functions[$__memo_name]="print -u2 '$__memo_name needs a whole window. Use it in the Terminal app.'; return 1"
done
less() { command cat "$@" }
more() { command cat "$@" }
export EDITOR=false VISUAL=false

# A stopped command makes zsh leave every loop it is in, this one too. In a sourced file it leaves only that.
__memo_step=$__memo_dir/step.zsh
print -r -- '{ eval "$__memo_code" } always { __memo_status=$?; TRY_BLOCK_ERROR=0; TRY_BLOCK_INTERRUPT=0 }' >$__memo_step

while true; do
  __memo_stopped=0
  IFS= read -r __memo_line || { (( __memo_stopped )) && continue; break }
  [[ $__memo_line == $'\x1e'$__memo_token$'\trun\t'* ]] || continue
  __memo_code=$(<${__memo_line#*$'\trun\t'})
  __memo_stopped=0 __memo_status=0
  source $__memo_step
  __memo_finish $__memo_status
done
zshexit() { : }
